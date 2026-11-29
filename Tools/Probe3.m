// 诊断用：列出某个类里与输入法/输入模式相关的选择器。
// 用法：spprobe3 类名 关键词
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 2) {
            printf("usage: spprobe3 Class [needle]\n");
            return 1;
        }
        const char *needle = argc > 2 ? argv[2] : "";
        Class cls = objc_getClass(argv[1]);
        if (cls == Nil) {
            printf("%s: NOT FOUND\n", argv[1]);
            return 1;
        }
        NSMutableArray *names = [NSMutableArray array];
        unsigned int count = 0;
        Method *methods = class_copyMethodList(cls, &count);
        for (unsigned int i = 0; i < count; i++) {
            const char *sel = sel_getName(method_getName(methods[i]));
            if (needle[0] == 0 || strstr(sel, needle) != NULL) {
                [names addObject:[NSString stringWithFormat:@"%s %s", sel, method_getTypeEncoding(methods[i])]];
            }
        }
        free(methods);
        for (NSString *line in names) {
            printf("%s\n", line.UTF8String);
        }
    }
    return 0;
}
