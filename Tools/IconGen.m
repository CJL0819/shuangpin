// 生成图标：圆角方块 + 蓝紫渐变 + 白色「拼」字。
// 用法：IconGen <输出目录>（相对路径即可），写出
//   icon.png / icon@2x.png / icon@3x.png（29pt 设置页图标）
//   以及 1024px 的 apelin-icon.png（Apelin 项目图标）
#import <UIKit/UIKit.h>

static UIImage *SPMakeIcon(CGFloat side) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 1.0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGRect rect = CGRectMake(0, 0, side, side);

    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:rect
                                                    cornerRadius:side * 0.2237];
    [path addClip];

    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGFloat components[8] = {0.29f, 0.44f, 1.00f, 1.0f,
                             0.62f, 0.31f, 0.98f, 1.0f};
    CGGradientRef gradient = CGGradientCreateWithColorComponents(space, components, NULL, 2);
    CGContextDrawLinearGradient(context, gradient, CGPointMake(0, 0), CGPointMake(side, side), 0);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);


    NSString *glyph = @"拼";
    UIFont *font = [UIFont systemFontOfSize:side * 0.52 weight:UIFontWeightBold];
    NSDictionary *attributes = @{NSFontAttributeName: font,
                                 NSForegroundColorAttributeName: [UIColor whiteColor]};
    CGSize size = [glyph sizeWithAttributes:attributes];
    [glyph drawAtPoint:CGPointMake((side - size.width) / 2.0, (side - size.height) / 2.0)
        withAttributes:attributes];

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

static BOOL SPWrite(NSString *directory, NSString *name, CGFloat side) {
    UIImage *image = SPMakeIcon(side);
    NSData *data = UIImagePNGRepresentation(image);
    if (data == nil) {
        fprintf(stderr, "render failed: %s\n", name.UTF8String);
        return NO;
    }
    NSString *path = [directory stringByAppendingPathComponent:name];
    BOOL ok = [data writeToFile:path atomically:YES];
    printf("%s: %s (%lu bytes)\n", name.UTF8String, ok ? "ok" : "failed", (unsigned long)data.length);
    return ok;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *directory = argc > 1 ? [NSString stringWithUTF8String:argv[1]] : @".";
        BOOL ok = SPWrite(directory, @"icon.png", 29);
        ok = SPWrite(directory, @"icon@2x.png", 58) && ok;
        ok = SPWrite(directory, @"icon@3x.png", 87) && ok;
        ok = SPWrite(directory, @"apelin-icon.png", 1024) && ok;
        // 仓库根目录再放一张 256px 的，给包管理器当 Icon 用。
        if ([directory isEqualToString:@"."]) {
            ok = SPWrite(directory, @"icon-256.png", 256) && ok;
        }
        return ok ? 0 : 1;
    }
}
