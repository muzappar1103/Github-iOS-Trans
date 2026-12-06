//
//  GHTLanguage.m
//  GHTrans
//

#import "GHTLanguage.h"
#import "GHTConfig.h"
#import <CommonCrypto/CommonDigest.h>
#import <NaturalLanguage/NaturalLanguage.h>

static NSRegularExpression *GHTRegex(NSString *pattern) {
    static NSMutableDictionary<NSString *, NSRegularExpression *> *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSMutableDictionary dictionary];
    });
    @synchronized (cache) {
        NSRegularExpression *re = cache[pattern];
        if (!re) {
            re = [NSRegularExpression regularExpressionWithPattern:pattern
                                                           options:NSRegularExpressionCaseInsensitive
                                                             error:NULL];
            if (re) cache[pattern] = re;
        }
        return re;
    }
}

static BOOL GHTRegexMatches(NSString *pattern, NSString *text) {
    NSRegularExpression *re = GHTRegex(pattern);
    if (!re || text.length == 0) return NO;
    return [re firstMatchInString:text options:0 range:NSMakeRange(0, text.length)] != nil;
}

static NSString *GHTEscapedPattern(NSString *literal) {
    NSCharacterSet *meta = [NSCharacterSet characterSetWithCharactersInString:@"\\^$.|?*+()[]{}"];
    NSMutableString *out = [NSMutableString stringWithCapacity:literal.length];
    for (NSUInteger i = 0; i < literal.length; i++) {
        unichar c = [literal characterAtIndex:i];
        if ([meta characterIsMember:c]) [out appendString:@"\\"];
        [out appendFormat:@"%C", c];
    }
    return out;
}

@implementation GHTLanguage

#pragma mark - Heuristics

+ (BOOL)containsCJK:(NSString *)text {
    if (text.length == 0) return NO;
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        if ((c >= 0x4E00 && c <= 0x9FFF) || (c >= 0x3400 && c <= 0x4DBF) ||
            (c >= 0x3040 && c <= 0x30FF) || (c >= 0xAC00 && c <= 0xD7AF)) {
            return YES;
        }
    }
    return NO;
}

+ (BOOL)isMonospacedFont:(UIFont *)font {
    if (!font) return NO;
    NSString *name = [font.fontName lowercaseString];
    NSString *family = [font.familyName lowercaseString];
    NSArray<NSString *> *needles = @[@"mono", @"menlo", @"courier", @"consolas", @"sfmono", @"andale"];
    for (NSString *needle in needles) {
        if ([name containsString:needle] || [family containsString:needle]) return YES;
    }
    return NO;
}

+ (BOOL)isExactIgnoredWord:(NSString *)text config:(GHTConfig *)config {
    NSString *normalized = [[text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
    if (normalized.length == 0) return NO;
    for (NSString *word in config.ignoreWords) {
        if ([[word lowercaseString] isEqualToString:normalized]) return YES;
    }
    return NO;
}

+ (BOOL)isLikelyHandleOrRepo:(NSString *)text {
    if (text.length < 2 || text.length > 39) return NO;
    if ([text containsString:@" "]) return NO;
    return GHTRegexMatches(@"^[a-z0-9][a-z0-9._-]*$", text);
}

+ (BOOL)looksLikeURLOrCode:(NSString *)text {
    if ([text containsString:@"://"] || [text hasPrefix:@"www."]) return YES;
    if ([text containsString:@"```"]) return YES;
    if ([text hasPrefix:@"$ "] || [text hasPrefix:@"```"]) return YES;

    // 仓库名 / 用户名：yetone/magpie、yetone / magpie
    if (GHTRegexMatches(@"^[\\w.-]+\\s*/\\s*[\\w.-]+$", text)) return YES;

    // 常见命令前缀
    NSArray<NSString *> *commands = @[@"git ", @"curl ", @"wget ", @"brew ", @"npm ", @"yarn ",
                                      @"pnpm ", @"pip ", @"python ", @"sudo ", @"cd ", @"./",
                                      @"docker ", @"kubectl ", @"make ", @"ssh ", @"scp "];
    for (NSString *cmd in commands) {
        // 命令前缀区分大小写，避免把 "Git is…"、"Make sure…" 这类正常句子误判为代码。
        if ([text hasPrefix:cmd]) return YES;
    }

    // 邮箱
    if (GHTRegexMatches(@"^[\\w.+-]+@[\\w-]+(\\.[\\w-]+)+$", text)) return YES;

    // 纯 URL / 域名
    if (GHTRegexMatches(@"^[\\w-]+(\\.[\\w-]+)+([/?#].*)?$", text)) return YES;

    // 版本号（短串）
    if (text.length <= 56 && GHTRegexMatches(@"^[\\w .@/+-]*v?\\d+(\\.\\d+){1,4}([-+][\\w.]+)?$", text)) return YES;

    // commit hash
    if (GHTRegexMatches(@"^(?=[0-9a-f]*[0-9])[0-9a-f]{7,40}$", text)) return YES;

    // 文件路径 / 文件名
    if (![text containsString:@" "] && GHTRegexMatches(@"^[\\w.@~+-]+(/[\\w.@~+-]+)+/?$", text)) return YES;

    // @handle / [bot] 句柄
    if ([text hasPrefix:@"@"] && ![text containsString:@" "]) return YES;
    if (GHTRegexMatches(@"^[A-Za-z0-9_.\\[\\]-]+$", text) &&
        ([text containsString:@"["] || [text containsString:@"]"] ||
         [text containsString:@"_"] || [text containsString:@"."])) {
        return YES;
    }

    // 函数调用 / 标识符
    if (GHTRegexMatches(@"^[A-Za-z_][A-Za-z0-9_]*\\([^)]*\\)$", text)) return YES;
    if (GHTRegexMatches(@"^[A-Za-z0-9_]*[0-9_][A-Za-z0-9_]*$", text)) return YES;

    // JSON / 代码片段
    if (![text containsString:@" "] && ([text containsString:@"{"] || [text containsString:@"}"])) return YES;

    return NO;
}

+ (BOOL)hasCodeLikeToken:(NSString *)text {
    NSArray<NSString *> *parts = [text componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    for (NSString *part in parts) {
        if (part.length < 4) continue;
        if (![part containsString:@"."]) continue;
        if (GHTRegexMatches(@"^[\\w.@+-]+\\.(png|jpe?g|gif|svg|webp|json|ya?ml|toml|md|sh|py|js|ts|swift|m|mm|h|zip|tar|gz|dmg|exe|apk|ipa|txt|lock|plist|xml|html?)$", part)) {
            return YES;
        }
    }
    return NO;
}

+ (BOOL)isPredominantlyEnglish:(NSString *)text {
    // 短标签（标题、按钮、状态）不跑语言识别，避免误判与性能开销。
    if (text.length < 48) return YES;

    static NLLanguageRecognizer *recognizer;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        recognizer = [NLLanguageRecognizer new];
    });

    @synchronized (recognizer) {
        [recognizer reset];
        [recognizer processString:text];
        NLLanguage language = recognizer.dominantLanguage;
        if (language.length == 0) return YES;
        return [language isEqualToString:NLLanguageEnglish];
    }
}

+ (BOOL)isTranslatableText:(NSString *)text font:(UIFont *)font config:(GHTConfig *)config {
    if (![text isKindOfClass:NSString.class]) return NO;

    NSString *trimmed = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length < 2 || trimmed.length > 1200) return NO;

    // 已经有较多 CJK 字符：视为已翻译
    if ([self containsCJK:trimmed]) {
        NSUInteger cjk = 0, meaningful = 0;
        for (NSUInteger i = 0; i < trimmed.length; i++) {
            unichar c = [trimmed characterAtIndex:i];
            if ([[NSCharacterSet whitespaceAndNewlineCharacterSet] characterIsMember:c]) continue;
            meaningful++;
            if ((c >= 0x4E00 && c <= 0x9FFF) || (c >= 0x3400 && c <= 0x4DBF) ||
                (c >= 0x3040 && c <= 0x30FF) || (c >= 0xAC00 && c <= 0xD7AF)) {
                cjk++;
            }
        }
        if (meaningful > 0 && (CGFloat)cjk / meaningful > 0.10) return NO;
    }

    // 去掉占位符后再判断是否还有英文
    NSString *probe = [trimmed stringByReplacingOccurrencesOfString:@"⟦[A-Za-z]+\\d+⟧"
                                                          withString:@""
                                                             options:NSRegularExpressionSearch
                                                               range:NSMakeRange(0, trimmed.length)];
    if (probe.length < 2) return NO;

    NSRange letterRange = [probe rangeOfCharacterFromSet:[NSCharacterSet letterCharacterSet]];
    if (letterRange.location == NSNotFound) return NO;
    if (!GHTRegexMatches(@"[A-Za-z]", probe)) return NO;

    if ([self isExactIgnoredWord:trimmed config:config]) return NO;
    if (![self isPredominantlyEnglish:trimmed]) return NO;
    if ([self isMonospacedFont:font]) return NO;
    if ([self looksLikeURLOrCode:trimmed]) return NO;
    if ([self hasCodeLikeToken:trimmed]) return NO;

    // 以 4 空格或 Tab 开头的多行文本，通常是代码块
    if ([trimmed hasPrefix:@"    "] || [trimmed hasPrefix:@"\t"]) return NO;

    return YES;
}

#pragma mark - Hash & Cache key

+ (NSString *)sha256Hex:(NSString *)input {
    NSData *data = [input dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData data];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *out = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        [out appendFormat:@"%02x", digest[i]];
    }
    return out;
}

+ (NSString *)cacheKeyForText:(NSString *)text config:(GHTConfig *)config {
    NSString *payload = [NSString stringWithFormat:@"%@|%@|%@|%@",
                         config.model ?: @"",
                         config.targetLanguage ?: @"zh-Hans",
                         [config ignoreSignature],
                         text ?: @""];
    return [self sha256Hex:payload];
}

#pragma mark - Ignore-word placeholders

+ (NSString *)protectedText:(NSString *)text
                     config:(GHTConfig *)config
                     tokens:(NSArray<NSDictionary<NSString *, NSString *> *> **)tokens {
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *collected = [NSMutableArray array];
    if (text.length == 0 || config.ignoreWords.count == 0) {
        if (tokens) *tokens = collected;
        return text ?: @"";
    }

    NSArray<NSString *> *words = [config.ignoreWords sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        return [@(b.length) compare:@(a.length)];
    }];

    NSMutableString *result = [text mutableCopy];
    for (NSString *word in words) {
        if (word.length < 2) continue;
        NSString *escaped = GHTEscapedPattern(word);
        // 全大写缩写（API/CLI/SDK/URL…）加词边界，避免命中 CAPITAL 这类普通单词；
        // 品牌名（GitHub/macOS…）不加边界，以便保护 GitHubActions 这类复合写法。
        BOOL isAcronym = word.length <= 6 && [word isEqualToString:word.uppercaseString];
        NSString *pattern = isAcronym
            ? [NSString stringWithFormat:@"(?<![A-Za-z0-9])%@(?![A-Za-z0-9])", escaped]
            : escaped;
        NSRegularExpression *re = GHTRegex(pattern);
        if (!re) continue;

        NSArray<NSTextCheckingResult *> *matches = [re matchesInString:result
                                                               options:0
                                                                 range:NSMakeRange(0, result.length)];
        if (matches.count == 0) continue;

        // 逆序替换，避免 range 失效
        for (NSTextCheckingResult *match in matches.reverseObjectEnumerator) {
            if (match.range.location == NSNotFound || NSMaxRange(match.range) > result.length) continue;
            NSString *actual = [result substringWithRange:match.range];
            NSString *token = [NSString stringWithFormat:@"⟦G%lu⟧", (unsigned long)collected.count];
            [result replaceCharactersInRange:match.range withString:token];
            [collected addObject:@{@"token": token, @"text": actual}];
        }
    }

    if (tokens) *tokens = collected.copy;
    return result.copy;
}

+ (NSString *)restoredText:(NSString *)text
                    tokens:(NSArray<NSDictionary<NSString *, NSString *> *> *)tokens {
    if (text.length == 0) return nil;
    if (tokens.count == 0) return text;

    NSString *result = text;
    for (NSDictionary<NSString *, NSString *> *entry in tokens) {
        NSString *token = entry[@"token"];
        NSString *original = entry[@"text"];
        if (token.length == 0 || original == nil) return nil;

        NSArray<NSString *> *parts = [result componentsSeparatedByString:token];
        if (parts.count != 2) return nil; // 缺失或重复
        result = [parts componentsJoinedByString:original];
    }

    // 不允许残留未知占位符
    if (GHTRegexMatches(@"⟦G\\d+⟧", result)) return nil;
    return result;
}

@end
