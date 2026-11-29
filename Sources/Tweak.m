// SPDX-License-Identifier: MIT
// Copyright (c) 2026 OwnGoal Studio
//
// 双拼显示：在系统键盘每个字母键的字母下方，显示当前双拼方案里这个键对应的
// 声母/韵母，方便确认键位。
//
// 系统键盘的键视图（UIKBKeyView）就在用到键盘的那个进程里：各个 App、以及
// SpringBoard（锁屏、主屏搜索）。所以过滤器要覆盖这些进程，见 apelin-project.json。
// 键位提示是加在键视图上的一个小 UILabel，跟着键的尺寸自动贴在底部。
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
static SPSchemeID SPScheme = SPSchemeIDXiaohe;

static CFStringRef SPDomain(void) {
    static CFStringRef domain;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        domain = CFStringCreateWithCString(kCFAllocatorDefault, APELIN_PACKAGE_ID, kCFStringEncodingUTF8);
    });
    return domain;
}

// 只有键视图已经在屏幕上时才走到这里，所以不必担心在构造函数里跟 cfprefsd 打交道。
static void SPReloadSettings(void) {
    Boolean valid = false;
    Boolean enabled = CFPreferencesGetAppBooleanValue(CFSTR("enabled"), SPDomain(), &valid);
    SPEnabled = valid ? (enabled ? YES : NO) : YES;

    SPSchemeID scheme = SPSchemeIDXiaohe;
    CFStringRef stored = CFPreferencesCopyAppValue(CFSTR("scheme"), SPDomain());
    if (stored != NULL) {
        if (CFGetTypeID(stored) == CFStringGetTypeID()) {
            scheme = SPSchemeIDForIdentifier((__bridge NSString *)stored);
        }
        CFRelease(stored);
    }
    SPScheme = scheme;
}

// 设置页改完会发 <包标识>/changed，收到就重新读一遍，并按新方案重画已有的键。
static void SPRefreshAttachedKeyViews(void);

static void SPEnsureSettings(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        SPReloadSettings();
        char name[192];
        snprintf(name, sizeof(name), "%s/changed", APELIN_PACKAGE_ID);
        int token = 0;
        notify_register_dispatch(name, &token, dispatch_get_main_queue(), ^(int __unused note) {
            SPReloadSettings();
            SPRefreshAttachedKeyViews();
        });
    });
}

#pragma mark - 键位提示

static const char SPHintLabelKey;
static NSHashTable *SPAttachedKeyViews;  // 弱引用，设置变了据此重画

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

// 键名来自键盘数据（UIKBTree 的 name）；取不到时退回键上那个单字母标签。
static NSString *SPLetterOfKeyView(UIView *keyView) {
    if ([keyView respondsToSelector:@selector(key)]) {
        id tree = [(id)keyView performSelector:@selector(key)];
        if (tree != nil && [tree respondsToSelector:@selector(name)]) {
            id name = [tree performSelector:@selector(name)];
            if ([name isKindOfClass:[NSString class]]) {
                NSString *letter = SPLetterFromString((NSString *)name);
                if (letter != nil) {
                    return letter;
                }
            }
        }
    }
    for (UIView *subview in keyView.subviews) {
        if ([subview isKindOfClass:[UILabel class]]) {
            NSString *letter = SPLetterFromString(((UILabel *)subview).text);
            if (letter != nil) {
                return letter;
            }
        }
    }
    return nil;
}

static UILabel *SPHintLabelFor(UIView *keyView) {
    UILabel *hint = objc_getAssociatedObject(keyView, &SPHintLabelKey);
    if (hint != nil) {
        return hint;
    }
    hint = [[UILabel alloc] initWithFrame:CGRectZero];
    hint.userInteractionEnabled = NO;
    hint.backgroundColor = [UIColor clearColor];
    hint.textAlignment = NSTextAlignmentCenter;
    hint.lineBreakMode = NSLineBreakByClipping;
    hint.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    if (@available(iOS 13.0, *)) {
        hint.textColor = [UIColor secondaryLabelColor];
    } else {
        hint.textColor = [UIColor grayColor];
    }
    [keyView addSubview:hint];
    objc_setAssociatedObject(keyView, &SPHintLabelKey, hint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return hint;
}

static void SPRefreshKeyView(UIView *keyView) {
    Class keyViewClass = SPKeyViewClass();
    if (keyViewClass == Nil || ![keyView isKindOfClass:keyViewClass]) {
        return;
    }
    SPEnsureSettings();

    UILabel *hint = objc_getAssociatedObject(keyView, &SPHintLabelKey);
    NSString *letter = SPLetterOfKeyView(keyView);
    NSString *text = (SPEnabled && letter.length > 0) ? SPHintForLetter(SPScheme, letter) : nil;
    CGSize size = keyView.bounds.size;
    if (text.length == 0 || size.width < 12.0 || size.height < 18.0) {
        hint.hidden = YES;
        return;
    }
    if (hint == nil) {
        hint = SPHintLabelFor(keyView);
        if (SPAttachedKeyViews == nil) {
            SPAttachedKeyViews = [NSHashTable weakObjectsHashTable];
        }
        [SPAttachedKeyViews addObject:keyView];
    }

    // 键太窄时把字号一路缩到 5pt；还放不下就只留主韵母。
    CGFloat usableWidth = size.width - 2.0;
    CGFloat fontSize = MIN(9.0, MAX(5.5, size.height * 0.19));
    NSString *shown = text;
    UIFont *font = nil;
    for (int attempt = 0; attempt < 2; attempt++) {
        BOOL fits = NO;
        while (fontSize >= 5.0) {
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
            font = [UIFont systemFontOfSize:5.0 weight:UIFontWeightSemibold];
            break;
        }
        shown = primary;
        fontSize = MIN(9.0, MAX(5.5, size.height * 0.19));
    }
    if (font == nil) {
        font = [UIFont systemFontOfSize:5.0 weight:UIFontWeightSemibold];
    }

    CGFloat lineHeight = ceil(font.lineHeight);
    CGRect frame = CGRectMake(0.0, size.height - lineHeight - 0.5, size.width, lineHeight);

    hint.hidden = NO;
    if (![hint.text isEqualToString:shown]) {
        hint.text = shown;
    }
    if (hint.font.pointSize != font.pointSize) {
        hint.font = font;
    }
    if (!CGRectEqualToRect(hint.frame, frame)) {
        hint.frame = frame;
    }
}

static void SPRefreshKeySubtree(UIView *view) {
    if (view == nil) {
        return;
    }
    SPRefreshKeyView(view);
    for (UIView *subview in [view.subviews copy]) {
        SPRefreshKeySubtree(subview);
    }
}

static void SPRefreshAttachedKeyViews(void) {
    for (UIView *keyView in SPAttachedKeyViews.allObjects) {
        SPRefreshKeyView(keyView);
    }
}

#pragma mark - 钩子

// 每个 (类, 方法) 各用一份 original，避免互相覆盖。

static void (*SPOrigKeyViewLayoutSubviews)(id, SEL);
static void SPKeyViewLayoutSubviews(id self, SEL _cmd) {
    SPOrigKeyViewLayoutSubviews(self, _cmd);
    SPRefreshKeyView(self);
}

static void (*SPOrigKeyViewDidMoveToSuperview)(id, SEL);
static void SPKeyViewDidMoveToSuperview(id self, SEL _cmd) {
    SPOrigKeyViewDidMoveToSuperview(self, _cmd);
    SPRefreshKeyView(self);
}

static void (*SPOrigKeyViewSetFrame)(id, SEL, CGRect);
static void SPKeyViewSetFrame(id self, SEL _cmd, CGRect frame) {
    SPOrigKeyViewSetFrame(self, _cmd, frame);
    SPRefreshKeyView(self);
}

static void (*SPOrigKeyplaneLayoutSubviews)(id, SEL);
static void SPKeyplaneLayoutSubviews(id self, SEL _cmd) {
    SPOrigKeyplaneLayoutSubviews(self, _cmd);
    SPRefreshKeySubtree(self);
}

static void (*SPOrigKeyplaneDidMoveToWindow)(id, SEL);
static void SPKeyplaneDidMoveToWindow(id self, SEL _cmd) {
    SPOrigKeyplaneDidMoveToWindow(self, _cmd);
    SPRefreshKeySubtree(self);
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
    Class keyplane = objc_getClass("UIKBKeyplaneView");

    SPInstallHook(keyView, @selector(layoutSubviews), (IMP)SPKeyViewLayoutSubviews, (IMP *)&SPOrigKeyViewLayoutSubviews);
    SPInstallHook(keyView, @selector(didMoveToSuperview), (IMP)SPKeyViewDidMoveToSuperview, (IMP *)&SPOrigKeyViewDidMoveToSuperview);
    SPInstallHook(keyView, @selector(setFrame:), (IMP)SPKeyViewSetFrame, (IMP *)&SPOrigKeyViewSetFrame);
    SPInstallHook(keyplane, @selector(layoutSubviews), (IMP)SPKeyplaneLayoutSubviews, (IMP *)&SPOrigKeyplaneLayoutSubviews);
    SPInstallHook(keyplane, @selector(didMoveToWindow), (IMP)SPKeyplaneDidMoveToWindow, (IMP *)&SPOrigKeyplaneDidMoveToWindow);

    os_log(TweakLog(), "ApelinKeys %{public}s hooks in %{public}s (keyplane %{public}s)",
           APELIN_BUILD_ID, getprogname(), keyplane != Nil ? "yes" : "no");
}
