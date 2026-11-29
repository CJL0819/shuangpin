// SPDX-License-Identifier: MIT
// Copyright (c) 2026 OwnGoal Studio
//
// 键位表按 A..Z 排列。斜杠前是主韵母，后面是同一个键上的其他韵母；
// 声母（zh/ch/sh）也写在对应键上，方便对照。
#import "SPScheme.h"

static NSString *const kSPHintsXiaohe[26] = {
    @"a", @"in", @"ao", @"ai", @"e", @"en", @"eng", @"ang",       // A - H
    @"ch/i", @"an", @"ing/uai", @"iang/uang", @"ian", @"iao",     // I - N
    @"o/uo", @"ie", @"iu", @"uan", @"ong/iong", @"üe",            // O - T
    @"sh/u", @"zh/ui", @"ei", @"ia/ua", @"un", @"ou",             // U - Z
};

static NSString *const kSPHintsMicrosoft[26] = {
    @"a", @"ou", @"iao", @"iang/uang", @"e", @"en", @"eng", @"ang",
    @"ch/i", @"an", @"ao", @"ai", @"ian", @"in",
    @"o/uo", @"un/ün", @"iu", @"er/uan", @"ong/iong", @"üe",
    @"sh/u", @"zh/ui", @"ia/ua", @"ie", @"ü/uai", @"ei",
};

static NSString *const kSPHintsZiranma[26] = {
    @"a", @"ou", @"iao", @"iang/uang", @"e", @"en", @"eng", @"ang",
    @"ch/i", @"an", @"ao", @"ai", @"ian", @"in",
    @"o/uo", @"un/ün", @"iu", @"uan", @"ong/iong", @"üe",
    @"sh/u", @"zh/ui/ü", @"ia/ua", @"ie", @"ing/uai", @"ei",
};

static NSString *const kSPHintsABC[26] = {
    @"zh/a", @"ou", @"in/uai", @"ia/ua", @"ch/e", @"en", @"eng", @"ang",
    @"i", @"an", @"ao", @"ai", @"ui/üe", @"un",
    @"o/uo", @"uan", @"ei", @"er/iu", @"ong/iong", @"iang/uang",
    @"u", @"sh", @"ian", @"ie", @"ing", @"iao",
};

static NSString *const kSPHintsPyjj[26] = {
    @"a", @"ia/ua", @"uan", @"ao", @"e", @"an", @"ang", @"iang/uang",
    @"sh", @"ian", @"iao", @"in", @"ie", @"iu",
    @"o/uo", @"ou", @"er/ing", @"en", @"ai", @"eng",
    @"ch/u", @"zh/ui", @"ei", @"üe/uai", @"ong/iong", @"un/ün",
};

static NSString *const *SPHintsForScheme(SPSchemeID scheme) {
    switch (scheme) {
        case SPSchemeIDXiaohe:    return kSPHintsXiaohe;
        case SPSchemeIDMicrosoft: return kSPHintsMicrosoft;
        case SPSchemeIDZiranma:   return kSPHintsZiranma;
        case SPSchemeIDABC:       return kSPHintsABC;
        case SPSchemeIDPyjj:      return kSPHintsPyjj;
        default:                  return kSPHintsZiranma;
    }
}

NSArray<NSString *> *SPSchemeIdentifiers(void) {
    static NSArray<NSString *> *identifiers;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        identifiers = @[@"xiaohe", @"microsoft", @"ziranma", @"abc", @"pyjj"];
    });
    return identifiers;
}

NSArray<NSString *> *SPSchemeNames(void) {
    return @[@"小鹤双拼", @"微软双拼", @"自然码", @"智能ABC", @"拼音加加"];
}

SPSchemeID SPSchemeIDForIdentifier(NSString *identifier) {
    if (![identifier isKindOfClass:[NSString class]] || identifier.length == 0) {
        return SPSchemeIDZiranma;
    }
    NSUInteger index = [SPSchemeIdentifiers() indexOfObject:identifier];
    if (index == NSNotFound || index >= (NSUInteger)SPSchemeIDCount) {
        return SPSchemeIDZiranma;
    }
    return (SPSchemeID)index;
}

NSString *SPHintForLetter(SPSchemeID scheme, NSString *letter) {
    if (letter.length != 1) {
        return nil;
    }
    unichar character = [letter characterAtIndex:0];
    if (character >= 'a' && character <= 'z') {
        character = (unichar)(character - 'a' + 'A');
    }
    if (character < 'A' || character > 'Z') {
        return nil;
    }
    if (scheme < 0 || scheme >= SPSchemeIDCount) {
        scheme = SPSchemeIDZiranma;
    }
    return SPHintsForScheme(scheme)[character - 'A'];
}
