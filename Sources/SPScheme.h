// SPDX-License-Identifier: MIT
// Copyright (c) 2026 OwnGoal Studio
//
// 双拼方案表：每种方案给出 26 个字母键上显示的第二码提示。
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, SPSchemeID) {
    SPSchemeIDXiaohe = 0,   // 小鹤双拼
    SPSchemeIDMicrosoft,    // 微软双拼
    SPSchemeIDZiranma,      // 自然码
    SPSchemeIDABC,          // 智能ABC
    SPSchemeIDPyjj,         // 拼音加加
    SPSchemeIDCount
};

/// 存进偏好设置里的标识，和 Root.plist 的 validValues 一致。
NSArray<NSString *> *SPSchemeIdentifiers(void);

/// 设置页里显示的名字，顺序同 SPSchemeIdentifiers()。
NSArray<NSString *> *SPSchemeNames(void);

/// 由标识取出方案；不认识的一律当作自然码。
SPSchemeID SPSchemeIDForIdentifier(NSString *identifier);

/// 某个字母键（"A".."Z"）在该方案下的提示，例如 "iang/uang"；不是字母键返回 nil。
NSString *SPHintForLetter(SPSchemeID scheme, NSString *letter);
