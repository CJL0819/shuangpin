// SPDX-License-Identifier: MIT
// Copyright (c) 2026 OwnGoal Studio
//
// 双拼显示：在系统键盘每个字母键的字母下方，显示当前双拼方案里这个键对应的
// 声母/韵母，方便确认键位。
//
// 做法：不等键视图，而是直接读 keyplane 的键数据。UIKBKeyplaneView 的
// keyplane 是一个 UIKBTree，里面的 keysOrderedByPosition 给出当前平面上每个键
// 的名字（Q、W…或 Shift-Key 这类）和位置。按这些位置在键盘平面视图上铺一层
// 不接收触摸的容器，把提示放在对应键的下方——坐标系就是键自己的坐标系。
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

#pragma mark - 取私有方法

static id SPCallObject(id object, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    if (object == nil || ![object respondsToSelector:selector]) {
        return nil;
    }
    IMP imp = [object methodForSelector:selector];
    id (*call)(id, SEL) = (id (*)(id, SEL))imp;
    return call(object, selector);
}

static CGRect SPCallRect(id object, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    if (object == nil || ![object respondsToSelector:selector]) {
        return CGRectZero;
    }
    IMP imp = [object methodForSelector:selector];
    CGRect (*call)(id, SEL) = (CGRect (*)(id, SEL))imp;
    return call(object, selector);
}

static NSString *SPStringForSelector(id object, NSString *selectorName) {
    id value = SPCallObject(object, selectorName);
    return [value isKindOfClass:[NSString class]] ? (NSString *)value : nil;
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

// 键名一般是单个字母；Shift-Key 这类取不到字母就跳过。
static NSString *SPLetterOfKeyTree(id key) {
    for (NSString *property in @[@"name", @"unhashedName", @"displayString", @"representedString"]) {
        NSString *letter = SPLetterFromString(SPStringForSelector(key, property));
        if (letter != nil) {
            return letter;
        }
    }
    return nil;
}

#pragma mark - 在 keyplane 上画提示

static const char SPOverlayKey;
static const char SPLabelPoolKey;
static NSHashTable *SPPlaneViews;  // 弱引用，设置变了据此重画

static UIColor *SPHintColor(void) {
    if (@available(iOS 13.0, *)) {
        return [UIColor secondaryLabelColor];
    }
    return [UIColor grayColor];
}

static UIView *SPOverlayForPlane(UIView *plane) {
    UIView *overlay = objc_getAssociatedObject(plane, &SPOverlayKey);
    if (overlay == nil) {
        overlay = [[UIView alloc] initWithFrame:plane.bounds];
        overlay.userInteractionEnabled = NO;
        overlay.backgroundColor = [UIColor clearColor];
        overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [plane addSubview:overlay];
        objc_setAssociatedObject(plane, &SPOverlayKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(plane, &SPLabelPoolKey, [NSMutableArray array], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (SPPlaneViews == nil) {
            SPPlaneViews = [NSHashTable weakObjectsHashTable];
        }
        [SPPlaneViews addObject:plane];
    }
    if (!CGRectEqualToRect(overlay.frame, plane.bounds)) {
        overlay.frame = plane.bounds;
    }
    if (plane.subviews.lastObject != overlay) {
        [plane bringSubviewToFront:overlay];
    }
    return overlay;
}

static UILabel *SPPooledLabel(UIView *overlay, NSMutableArray *pool, NSUInteger index) {
    if (index < pool.count) {
        return pool[index];
    }
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.userInteractionEnabled = NO;
    label.backgroundColor = [UIColor clearColor];
    label.textAlignment = NSTextAlignmentCenter;
    label.lineBreakMode = NSLineBreakByClipping;
    label.textColor = SPHintColor();
    [overlay addSubview:label];
    [pool addObject:label];
    return label;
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

    CGFloat lineHeight = ceil(font.lineHeight);
    label.hidden = NO;
    if (![label.text isEqualToString:shown]) {
        label.text = shown;
    }
    if (label.font.pointSize != font.pointSize) {
        label.font = font;
    }
    label.frame = CGRectMake(CGRectGetMinX(rect), CGRectGetMaxY(rect) - lineHeight - 0.5,
                             rect.size.width, lineHeight);
}

// 从 keyplane 的键数据里取每个字母键的名字和位置，按位置画提示。
static void SPRefreshPlaneView(UIView *plane) {
    SPEnsureSettings();

    id keyplane = SPCallObject(plane, @"keyplane");
    NSArray *keys = nil;
    if (keyplane != nil) {
        keys = SPCallObject(keyplane, @"keysOrderedByPosition");
    }
    UIView *overlay = nil;
    NSMutableArray *pool = nil;
    NSUInteger used = 0;

    if (SPEnabled && [keys isKindOfClass:[NSArray class]]) {
        overlay = SPOverlayForPlane(plane);
        overlay.hidden = NO;
        pool = objc_getAssociatedObject(plane, &SPLabelPoolKey);
        for (id key in keys) {
            NSString *letter = SPLetterOfKeyTree(key);
            if (letter.length == 0) {
                continue;
            }
            NSString *text = SPHintForLetter(SPScheme, letter);
            CGRect rect = SPCallRect(key, @"frame");
            if (text.length == 0 || rect.size.width < 12.0 || rect.size.height < 18.0) {
                continue;
            }
            UILabel *label = SPPooledLabel(overlay, pool, used++);
            SPApplyHintText(label, text, rect);
        }
        for (NSUInteger index = used; index < pool.count; index++) {
            UILabel *label = pool[index];
            label.hidden = YES;
        }

        static BOOL noted = NO;
        if (used > 0 && !noted) {
            noted = YES;
            SP_DIAG(@"画出提示 %lu 个 in %s（平面 %@，键数据 %lu 个）", (unsigned long)used, getprogname(),
                    NSStringFromCGRect(plane.frame), (unsigned long)keys.count);
            os_log(TweakLog(), "ApelinHint %{public}s %lu hints in %{public}s",
                   APELIN_BUILD_ID, (unsigned long)used, getprogname());
        }
    }
}

static void SPHideAllHints(void) {
    for (UIView *plane in SPPlaneViews.allObjects) {
        UIView *overlay = objc_getAssociatedObject(plane, &SPOverlayKey);
        overlay.hidden = YES;
    }
}

static void SPRefreshEverything(void) {
    for (UIView *plane in SPPlaneViews.allObjects) {
        UIView *overlay = objc_getAssociatedObject(plane, &SPOverlayKey);
        overlay.hidden = NO;
        SPRefreshPlaneView(plane);
    }
}

#pragma mark - 钩子

static void (*SPOrigPlaneLayoutSubviews)(id, SEL);
static void SPPlaneLayoutSubviews(id self, SEL _cmd) {
    SPOrigPlaneLayoutSubviews(self, _cmd);
    SPRefreshPlaneView(self);
}

static void (*SPOrigPlaneDidMoveToWindow)(id, SEL);
static void SPPlaneDidMoveToWindow(id self, SEL _cmd) {
    SPOrigPlaneDidMoveToWindow(self, _cmd);
    SPRefreshPlaneView(self);
}

static void (*SPOrigImplLayoutSubviews)(id, SEL);
static void SPImplLayoutSubviews(id self, SEL _cmd) {
    SPOrigImplLayoutSubviews(self, _cmd);
    // 键盘容器布局后，把它下面所有 keyplane 重新画一遍。
    Class planeClass = objc_getClass("UIKBKeyplaneView");
    if (planeClass == Nil) {
        return;
    }
    NSMutableArray *stack = [NSMutableArray arrayWithObject:self];
    while (stack.count > 0) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];
        if ([view isKindOfClass:planeClass]) {
            SPRefreshPlaneView(view);
            continue;
        }
        [stack addObjectsFromArray:view.subviews];
    }
}

static void SPInstallHook(Class cls, SEL selector, IMP replacement, IMP *original) {
    if (cls == Nil || !class_respondsToSelector(cls, selector)) {
        return;
    }
    MSHookMessageEx(cls, selector, replacement, original);
}

#pragma mark - 键盘通知

static void SPRefreshAllPlanesSoon(void) {
    for (NSNumber *delay in @[@0.02, @0.1, @0.3]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SPRefreshEverything();
        });
    }
}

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
                SPRefreshEverything();
                SPRefreshAllPlanesSoon();
            }];
        }
        NSArray<NSNotificationName> *hideNames = @[UIKeyboardWillHideNotification,
                                                  UIKeyboardDidHideNotification];
        for (NSNotificationName name in hideNames) {
            [center addObserverForName:name object:nil queue:queue usingBlock:^(NSNotification *__unused note) {
                SPHideAllHints();
            }];
        }
    });
}

__attribute__((constructor)) static void TweakInitialize(void) {
    // Apelin 的 confirm_loaded 找这一行，保留原样。
    os_log(TweakLog(), "ApelinLoaded %{public}s in %{public}s", APELIN_BUILD_ID, getprogname());

    Class keyView = objc_getClass("UIKBKeyView");
    if (keyView == Nil) {
        return;  // 不是画键盘的进程。
    }
    Class keyplane = objc_getClass("UIKBKeyplaneView");
    Class keyboardImpl = objc_getClass("UIKeyboardImpl");

    SPInstallHook(keyplane, @selector(layoutSubviews), (IMP)SPPlaneLayoutSubviews, (IMP *)&SPOrigPlaneLayoutSubviews);
    SPInstallHook(keyplane, @selector(didMoveToWindow), (IMP)SPPlaneDidMoveToWindow, (IMP *)&SPOrigPlaneDidMoveToWindow);
    SPInstallHook(keyboardImpl, @selector(layoutSubviews), (IMP)SPImplLayoutSubviews, (IMP *)&SPOrigImplLayoutSubviews);

    SPInstallKeyboardObservers();

    SP_DIAG(@"已加载 %@ in %s（impl=%d keyplane=%d）",
            @(APELIN_BUILD_ID), getprogname(), keyboardImpl != Nil, keyplane != Nil);
    os_log(TweakLog(), "ApelinKeys %{public}s hooks in %{public}s (impl %{public}s, keyplane %{public}s)",
           APELIN_BUILD_ID, getprogname(), keyboardImpl != Nil ? "yes" : "no", keyplane != Nil ? "yes" : "no");
}
