// SPDX-License-Identifier: MIT
// Copyright (c) 2026 OwnGoal Studio
//
// 设置页的主控制器：行由 Root.plist 描述，值存在包的偏好域里，
// 改完 Preferences 会发 <包标识>/changed，插件收到后重画键盘提示。
#import <Preferences/PSListController.h>

@interface ShuangpinHintsPrefsRootListController : PSListController
@end

@implementation ShuangpinHintsPrefsRootListController

- (NSArray *)specifiers {
    if (_specifiers == nil) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _specifiers;
}

@end
