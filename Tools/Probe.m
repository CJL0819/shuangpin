// 诊断用：在设备上静态查看 UIKit 里键盘相关的类、父类和实现的方法。
// 只读运行时信息，不创建界面。
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static BOOL SPClassIsSubclassOf(Class cls, Class ancestor) {
    for (Class c = cls; c != Nil; c = class_getSuperclass(c)) {
        if (c == ancestor) return YES;
    }
    return NO;
}

static BOOL SPNameMatches(const char *name, const char *const *needles) {
    for (int i = 0; needles[i] != NULL; i++) {
        if (strstr(name, needles[i]) != NULL) return YES;
    }
    return NO;
}

static void SPDumpOwnMethods(Class cls, const char *const *needles) {
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    NSMutableArray *names = [NSMutableArray array];
    for (unsigned int i = 0; i < count; i++) {
        const char *sel = sel_getName(method_getName(methods[i]));
        if (needles == NULL || SPNameMatches(sel, needles)) {
            [names addObject:[NSString stringWithUTF8String:sel]];
        }
    }
    free(methods);
    if (names.count > 0) {
        printf("    %s\n", [[names componentsJoinedByString:@", "] UTF8String]);
    }
}

static void SPDumpClass(const char *name) {
    Class cls = objc_getClass(name);
    if (cls == Nil) {
        printf("%s: NOT FOUND\n", name);
        return;
    }
    Class super = class_getSuperclass(cls);
    BOOL layout = NO, moveSuper = NO, moveWindow = NO, setFrame = NO, key = NO, label = NO;
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    for (unsigned int i = 0; i < count; i++) {
        const char *sel = sel_getName(method_getName(methods[i]));
        if (strcmp(sel, "layoutSubviews") == 0) layout = YES;
        if (strcmp(sel, "didMoveToSuperview") == 0) moveSuper = YES;
        if (strcmp(sel, "didMoveToWindow") == 0) moveWindow = YES;
        if (strcmp(sel, "setFrame:") == 0) setFrame = YES;
        if (strcmp(sel, "key") == 0) key = YES;
        if (strcmp(sel, "label") == 0) label = YES;
    }
    free(methods);
    printf("== %s  super=%s  own=%u  layoutSubviews=%d didMoveToSuperview=%d didMoveToWindow=%d setFrame=%d key=%d label=%d\n",
           name, super ? class_getName(super) : "-", count, layout, moveSuper, moveWindow, setFrame, key, label);
    static const char *const needles[] = {"ey", "ayout", "rame", "abel", "isplay", "raw", "uptodate", "update", NULL};
    SPDumpOwnMethods(cls, needles);
}

int main(void) {
    @autoreleasepool {
        static const char *const roots[] = {
            "UIKBKeyView", "UIKBKeyplaneView", "UIKBKeyplane", "UIKBTree", "UIKeyboardLayout",
            "UIKBKeyboard", "UIKeyboardImpl", "UIKBKeyplaneViewSubclass",
        };
        for (int i = 0; roots[i] != NULL; i++) {
            SPDumpClass(roots[i]);
        }

        Class keyView = objc_getClass("UIKBKeyView");
        Class keyplane = objc_getClass("UIKBKeyplaneView");
        int total = objc_getClassList(NULL, 0);
        Class *classes = (Class *)malloc(sizeof(Class) * (size_t)total);
        total = objc_getClassList(classes, total);
        printf("\n-- subclasses (%d classes scanned)\n", total);
        for (int i = 0; i < total; i++) {
            Class cls = classes[i];
            if (keyView != Nil && SPClassIsSubclassOf(cls, keyView) && cls != keyView) {
                printf("[[UIKBKeyView]] %s\n", class_getName(cls));
                SPDumpOwnMethods(cls, NULL);
            } else if (keyplane != Nil && SPClassIsSubclassOf(cls, keyplane) && cls != keyplane) {
                printf("[[UIKBKeyplaneView]] %s\n", class_getName(cls));
                SPDumpOwnMethods(cls, NULL);
            }
        }
        free(classes);

        printf("\n-- UIKBTree methods\n");
        Class tree = objc_getClass("UIKBTree");
        if (tree != Nil) {
            unsigned int count = 0;
            Method *methods = class_copyMethodList(tree, &count);
            NSMutableArray *names = [NSMutableArray array];
            for (unsigned int i = 0; i < count; i++) {
                [names addObject:[NSString stringWithUTF8String:sel_getName(method_getName(methods[i]))]];
            }
            free(methods);
            printf("%s\n", [[names componentsJoinedByString:@", "] UTF8String]);
        }
    }
    return 0;
}
