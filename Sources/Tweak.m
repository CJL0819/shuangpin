// SPDX-License-Identifier: MIT
// Copyright (c) 2026 OwnGoal Studio
//
// 双拼显示：在系统键盘每个字母键的字母下方，显示当前双拼方案里这个键对应的
// 声母/韵母，方便确认键位。
//
// iOS 17 上的键盘结构（用运行时探查确认过）：
//   UIKeyboardImpl         键盘容器
//   UIKBKeyplaneView       keyplane 视图，自己实现了 layoutSubviews
//   UIKBViewBackedKeyView  真正画出来的字母键，父类 UIKBKeyView
// 键上的字母是渲染出来的，不是 UILabel，所以字母从键数据 UIKBTree 取。
//
// 提示标签不放进键视图（会被键帽的渲染层盖住），也不做整屏覆盖层（坐标系容易
// 错，还会把缓存的键面画到屏幕角上）。做法是：把提示当按键的兄弟视图放进键所
// 在的那个平面视图里，位置直接用键自己的 frame，天然跟着键走。
#import <UIKit/UIKit.h>
#import <notify.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <substrate.h>

#import "SPScheme.h"

static os_log_t TweakLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create(APELIN_PACKAGE_ID, "tweak");
    });
    return log;
}

#pragma mark - 设置

static BOOL SPEnabled = YES;
static SPSchemeID SPScheme = SPSchemeIDZiranma;

static CFStringRef SPDomain(void) {
    static CFStringRef domain;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        domain = CFStringCreateWithCString(kCFAllocatorDefault, APELIN_PACKAGE_ID, kCFStringEncodingUTF8);
    });
    return domain;
}

static void SPReloadSettings(void) {
    Boolean valid = false;
    Boolean enabled = CFPreferencesGetAppBooleanValue(CFSTR("enabled"), SPDomain(), &valid);
    SPEnabled = valid ? (enabled ? YES : NO) : YES;

    SPSchemeID scheme = SPSchemeIDZiranma;
    CFStringRef stored = CFPreferencesCopyAppValue(CFSTR("scheme"), SPDomain());
    if (stored != NULL) {
        if (CFGetTypeID(stored) == CFStringGetTypeID()) {
            scheme = SPSchemeIDForIdentifier((__bridge NSString *)stored);
        }
        CFRelease(stored);
    }
    SPScheme = scheme;
}

static void SPRefreshEverything(void);

static void SPEnsureSettings(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        SPReloadSettings();
        char name[192];
        snprintf(name, sizeof(name), "%s/changed", APELIN_PACKAGE_ID);
        int token = 0;
        notify_register_dispatch(name, &token, dispatch_get_main_queue(), ^(int __unused note) {
            SPReloadSettings();
            SPRefreshEverything();
        });
    });
}

#pragma mark - 诊断（只在 Debug 里编译）

#if DEBUG
static void SPDiagLine(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
static void SPDiagLine(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"shuangpin-diag.log"];
    FILE *file = fopen(path.fileSystemRepresentation, "a");
    if (file == NULL) {
        return;
    }
    fprintf(file, "%s\n", line.UTF8String);
    fclose(file);
}
#define SP_DIAG(...) SPDiagLine(__VA_ARGS__)
#else
#define SP_DIAG(...) do {} while (0)
#endif

#pragma mark - 键数据

static const char SPHintLabelKey;
static NSHashTable *SPKeyViews;  // 弱引用，设置变了据此重画

static Class SPKeyViewClass(void) {
    static Class keyView;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        keyView = objc_getClass("UIKBKeyView");
    });
    return keyView;
}

static NSString *SPLetterFromString(NSString *string) {
    if (string.length != 1) {
        return nil;
    }
    unichar character = [string characterAtIndex:0];
    if (character >= 'a' && character <= 'z') {
        return [string uppercaseString];
    }
    if (character >= 'A' && character <= 'Z') {
        return string;
    }
    return nil;
}

static NSString *SPStringForSelector(id object, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    if (object == nil || ![object respondsToSelector:selector]) {
        return nil;
    }
    IMP imp = [object methodForSelector:selector];
    NSString *(*call)(id, SEL) = (NSString *(*)(id, SEL))imp;
    id value = call(object, selector);
    return [value isKindOfClass:[NSString class]] ? (NSString *)value : nil;
}

static NSString *SPLetterFromName(NSString *string) {
    if (![string isKindOfClass:[NSString class]] || string.length == 0) {
        return nil;
    }
    NSString *letter = SPLetterFromString(string);
    if (letter != nil) {
        return letter;
    }
    for (NSString *piece in [string componentsSeparatedByString:@"-"]) {
        letter = SPLetterFromString(piece);
        if (letter != nil) {
            return letter;
        }
    }
    return nil;
}

static NSString *SPLetterInSubviews(UIView *view) {
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:[UILabel class]]) {
            NSString *letter = SPLetterFromString(((UILabel *)subview).text);
            if (letter != nil) {
                return letter;
            }
        }
        NSString *letter = SPLetterInSubviews(subview);
        if (letter != nil) {
            return letter;
        }
    }
    return nil;
}

static NSString *SPLetterOfTree(id tree) {
    if (![tree isKindOfClass:[NSObject class]]) {
        return nil;
    }
    for (NSString *property in @[@"unhashedName", @"name", @"displayString", @"representedString", @"fullRepresentedString"]) {
        NSString *letter = SPLetterFromName(SPStringForSelector(tree, property));
        if (letter != nil) {
            return letter;
        }
    }
    return nil;
}

static id SPKeyTreeOfKeyView(UIView *keyView) {
    if (![keyView respondsToSelector:@selector(key)]) {
        return nil;
    }
    SEL keySelector = @selector(key);
    IMP imp = [keyView methodForSelector:keySelector];
    id (*call)(id, SEL) = (id (*)(id, SEL))imp;
    return call(keyView, keySelector);
}

#pragma mark - 提示标签

static UIColor *SPHintColor(void) {
    if (@available(iOS 13.0, *)) {
        return [UIColor secondaryLabelColor];
    }
    return [UIColor grayColor];
}

// 键太窄时把字号一路缩到 4pt；还放不下就只留主韵母。
static void SPApplyHintText(UILabel *label, NSString *text, CGRect rect) {
    CGFloat usableWidth = rect.size.width - 2.0;
    CGFloat fontSize = MIN(7.5, MAX(5.0, rect.size.height * 0.16));
    NSString *shown = text;
    UIFont *font = nil;
    for (int attempt = 0; attempt < 2; attempt++) {
        BOOL fits = NO;
        while (fontSize >= 4.0) {
            font = [UIFont systemFontOfSize:fontSize weight:UIFontWeightSemibold];
            if ([shown sizeWithAttributes:@{NSFontAttributeName: font}].width <= usableWidth) {
                fits = YES;
                break;
            }
            fontSize -= 0.5;
        }
        if (fits) {
            break;
        }
        NSString *primary = [[text componentsSeparatedByString:@"/"] firstObject];
        if (primary.length == 0 || [primary isEqualToString:shown]) {
            font = [UIFont systemFontOfSize:4.5 weight:UIFontWeightSemibold];
            break;
        }
        shown = primary;
        fontSize = MIN(7.5, MAX(5.0, rect.size.height * 0.16));
    }
    if (font == nil) {
        font = [UIFont systemFontOfSize:4.5 weight:UIFontWeightSemibold];
    }

    label.hidden = NO;
    if (![label.text isEqualToString:shown]) {
        label.text = shown;
    }
    if (label.font.pointSize != font.pointSize) {
        label.font = font;
    }
    CGFloat lineHeight = ceil(font.lineHeight);
    label.frame = CGRectMake(CGRectGetMinX(rect), CGRectGetMaxY(rect) - lineHeight - 0.5, rect.size.width, lineHeight);
}

static void SPRefreshKeyView(UIView *keyView, id knownTree) {
    Class keyViewClass = SPKeyViewClass();
    if (keyViewClass == Nil || ![keyView isKindOfClass:keyViewClass]) {
        return;
    }
    UIView *plane = keyView.superview;
    if (plane == nil || [plane isKindOfClass:keyViewClass]) {
        return;  // 还没挂上去，或者是被外层键包着的内层键。
    }
    SPEnsureSettings();

    UILabel *label = objc_getAssociatedObject(keyView, &SPHintLabelKey);
    if (label != nil && label.superview != plane) {
        [label removeFromSuperview];
        label = nil;
    }

    id tree = knownTree != nil ? knownTree : SPKeyTreeOfKeyView(keyView);
    NSString *letter = SPLetterOfTree(tree);
    if (letter == nil) {
        letter = SPLetterInSubviews(keyView);
    }
    NSString *text = (SPEnabled && letter.length > 0) ? SPHintForLetter(SPScheme, letter) : nil;
    CGRect rect = [keyView convertRect:keyView.bounds toView:plane];
    if (text.length == 0 || rect.size.width < 12.0 || rect.size.height < 18.0 || keyView.window == nil) {
        label.hidden = YES;
        return;
    }

    if (label == nil) {
        label = [[UILabel alloc] initWithFrame:CGRectZero];
        label.userInteractionEnabled = NO;
        label.backgroundColor = [UIColor clearColor];
        label.textAlignment = NSTextAlignmentCenter;
        label.lineBreakMode = NSLineBreakByClipping;
        label.textColor = SPHintColor();
        [plane addSubview:label];
        objc_setAssociatedObject(keyView, &SPHintLabelKey, label, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (SPKeyViews == nil) {
            SPKeyViews = [NSHashTable weakObjectsHashTable];
        }
        [SPKeyViews addObject:keyView];

        static BOOL noted = NO;
        if (!noted) {
            noted = YES;
            os_log(TweakLog(), "ApelinHint %{public}s first hint %{public}s in %{public}s",
                   APELIN_BUILD_ID, letter.UTF8String, getprogname());
            SP_DIAG(@"第一个提示：键 %s，键类 %s，平面类 %s，键框 %@",
                    letter.UTF8String, class_getName(object_getClass(keyView)),
                    class_getName(object_getClass(plane)), NSStringFromCGRect(rect));
        }
    }
    SPApplyHintText(label, text, rect);
    if (plane.subviews.lastObject != label) {
        [plane bringSubviewToFront:label];
    }
}

static void SPRefreshKeySubtree(UIView *view) {
    if (view == nil) {
        return;
    }
    Class keyViewClass = SPKeyViewClass();
    if (keyViewClass != Nil && [view isKindOfClass:keyViewClass]) {
        SPRefreshKeyView(view, nil);
        return;
    }
    for (UIView *subview in [view.subviews copy]) {
        SPRefreshKeySubtree(subview);
    }
}

static void SPRefreshEverything(void) {
    for (UIView *keyView in SPKeyViews.allObjects) {
        SPRefreshKeyView(keyView, nil);
    }
}

static void SPHideEverything(void) {
    for (UIView *keyView in SPKeyViews.allObjects) {
        UILabel *label = objc_getAssociatedObject(keyView, &SPHintLabelKey);
        label.hidden = YES;
    }
}

// 键盘不在 UIKeyboardImpl 下面，那就整扇窗口找一遍键视图。
static void SPRefreshAllWindows(void) {
    Class appClass = objc_getClass("UIApplication");
    if (appClass == Nil || ![appClass respondsToSelector:@selector(sharedApplication)]) {
        return;
    }
    id (*shared)(id, SEL) = (id (*)(id, SEL))[appClass methodForSelector:@selector(sharedApplication)];
    id app = shared(appClass, @selector(sharedApplication));
    if (app == nil || ![app respondsToSelector:@selector(windows)]) {
        return;
    }
    NSArray *(*windowsOf)(id, SEL) = (NSArray *(*)(id, SEL))[app methodForSelector:@selector(windows)];
    NSArray *windows = windowsOf(app, @selector(windows));
    for (UIWindow *window in [windows copy]) {
        SPRefreshKeySubtree(window);
    }
}

static void SPRefreshAllWindowsSoon(void) {
    for (NSNumber *delay in @[@0.02, @0.1, @0.3]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SPRefreshAllWindows();
        });
    }
}

// 布局钩子来得频繁，合并成一次整窗重画。
static void SPRequestFullRefresh(void) {
    static BOOL pending = NO;
    if (pending) {
        return;
    }
    pending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.02 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        pending = NO;
        SPRefreshAllWindows();
    });
}

// 键盘出现/改变尺寸时补画，收起时立刻隐藏。
static void SPInstallKeyboardObservers(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        NSOperationQueue *queue = [NSOperationQueue mainQueue];
        NSArray<NSNotificationName> *showNames = @[UIKeyboardWillShowNotification,
                                                   UIKeyboardDidShowNotification,
                                                   UIKeyboardWillChangeFrameNotification];
        for (NSNotificationName name in showNames) {
            [center addObserverForName:name object:nil queue:queue usingBlock:^(NSNotification *__unused note) {
                SPRefreshAllWindows();
                SPRefreshAllWindowsSoon();
            }];
        }
        NSArray<NSNotificationName> *hideNames = @[UIKeyboardWillHideNotification,
                                                  UIKeyboardDidHideNotification];
        for (NSNotificationName name in hideNames) {
            [center addObserverForName:name object:nil queue:queue usingBlock:^(NSNotification *__unused note) {
                SPHideEverything();
            }];
        }
    });
}

#pragma mark - 钩子

// 每个 (类, 方法) 各用一份 original，避免互相覆盖。

static void (*SPOrigImplLayoutSubviews)(id, SEL);
static void SPImplLayoutSubviews(id self, SEL _cmd) {
    SPOrigImplLayoutSubviews(self, _cmd);
    SPRefreshKeySubtree(self);
    SPRequestFullRefresh();
}

static void (*SPOrigPlaneLayoutSubviews)(id, SEL);
static void SPPlaneLayoutSubviews(id self, SEL _cmd) {
    SPOrigPlaneLayoutSubviews(self, _cmd);
    for (UIView *subview in [self subviews]) {
        SPRefreshKeyView(subview, nil);
    }
    SPRequestFullRefresh();
}

static void (*SPOrigPlaneDidMoveToWindow)(id, SEL);
static void SPPlaneDidMoveToWindow(id self, SEL _cmd) {
    SPOrigPlaneDidMoveToWindow(self, _cmd);
    for (UIView *subview in [self subviews]) {
        SPRefreshKeyView(subview, nil);
    }
    SPRequestFullRefresh();
}

static void (*SPOrigKeyViewSetFrame)(id, SEL, CGRect);
static void SPKeyViewSetFrame(id self, SEL _cmd, CGRect frame) {
    SPOrigKeyViewSetFrame(self, _cmd, frame);
    SPRefreshKeyView(self, nil);
}

static void (*SPOrigKeyViewDidMoveToSuperview)(id, SEL);
static void SPKeyViewDidMoveToSuperview(id self, SEL _cmd) {
    SPOrigKeyViewDidMoveToSuperview(self, _cmd);
    SPRefreshKeyView(self, nil);
}

static void (*SPOrigKeyViewUpdate)(id, SEL, id, id);
static void SPKeyViewUpdate(id self, SEL _cmd, id keyplane, id key) {
    SPOrigKeyViewUpdate(self, _cmd, keyplane, key);
    SPRefreshKeyView(self, key);
}

static void (*SPOrigBackedKeyViewUpdate)(id, SEL, id, id);
static void SPBackedKeyViewUpdate(id self, SEL _cmd, id keyplane, id key) {
    SPOrigBackedKeyViewUpdate(self, _cmd, keyplane, key);
    SPRefreshKeyView(self, key);
}

static void (*SPOrigContainerKeyViewUpdate)(id, SEL, id, id);
static void SPContainerKeyViewUpdate(id self, SEL _cmd, id keyplane, id key) {
    SPOrigContainerKeyViewUpdate(self, _cmd, keyplane, key);
    SPRefreshKeyView(self, key);
}

static void SPInstallHook(Class cls, SEL selector, IMP replacement, IMP *original) {
    if (cls == Nil || !class_respondsToSelector(cls, selector)) {
        return;
    }
    MSHookMessageEx(cls, selector, replacement, original);
}

__attribute__((constructor)) static void TweakInitialize(void) {
    // Apelin 的 confirm_loaded 找这一行，保留原样。
    os_log(TweakLog(), "ApelinLoaded %{public}s in %{public}s", APELIN_BUILD_ID, getprogname());

    Class keyView = objc_getClass("UIKBKeyView");
    if (keyView == Nil) {
        return;  // 不是画键盘的进程。
    }
    Class keyboardImpl = objc_getClass("UIKeyboardImpl");
    Class keyplane = objc_getClass("UIKBKeyplaneView");

    SPInstallHook(keyboardImpl, @selector(layoutSubviews), (IMP)SPImplLayoutSubviews, (IMP *)&SPOrigImplLayoutSubviews);
    SPInstallHook(keyplane, @selector(layoutSubviews), (IMP)SPPlaneLayoutSubviews, (IMP *)&SPOrigPlaneLayoutSubviews);
    SPInstallHook(keyplane, @selector(didMoveToWindow), (IMP)SPPlaneDidMoveToWindow, (IMP *)&SPOrigPlaneDidMoveToWindow);
    SPInstallHook(keyView, @selector(setFrame:), (IMP)SPKeyViewSetFrame, (IMP *)&SPOrigKeyViewSetFrame);
    SPInstallHook(keyView, @selector(didMoveToSuperview), (IMP)SPKeyViewDidMoveToSuperview, (IMP *)&SPOrigKeyViewDidMoveToSuperview);
    SPInstallHook(keyView, @selector(updateForKeyplane:key:), (IMP)SPKeyViewUpdate, (IMP *)&SPOrigKeyViewUpdate);
    SPInstallHook(objc_getClass("UIKBViewBackedKeyView"), @selector(updateForKeyplane:key:), (IMP)SPBackedKeyViewUpdate, (IMP *)&SPOrigBackedKeyViewUpdate);
    SPInstallHook(objc_getClass("UIKBContainerKeyView"), @selector(updateForKeyplane:key:), (IMP)SPContainerKeyViewUpdate, (IMP *)&SPOrigContainerKeyViewUpdate);

    SPInstallKeyboardObservers();

    SP_DIAG(@"已加载 %@ in %s（impl=%d keyplane=%d）",
            @(APELIN_BUILD_ID), getprogname(), keyboardImpl != Nil, keyplane != Nil);
    os_log(TweakLog(), "ApelinKeys %{public}s hooks in %{public}s (impl %{public}s, keyplane %{public}s)",
           APELIN_BUILD_ID, getprogname(), keyboardImpl != Nil ? "yes" : "no", keyplane != Nil ? "yes" : "no");
}
