//
//  GHTConfig.m
//  GHTrans
//

#import "GHTConfig.h"
#import "GHTKeychain.h"
#import "GHTLanguage.h"
#import <fnmatch.h>

NSNotificationName const GHTConfigDidChangeNotification = @"GHTConfigDidChangeNotification";

// 注：文件作用域的 ObjC 数组字面量在旧版 clang（如手机自带）上不是编译期常量，
// 因此 GHTModelOptions 改为 constructor 内初始化，外部类型保持只读语义。
NSArray<NSString *> * GHTModelOptions = nil;
NSString * const GHTModelDefault = @"deepseek-v4-flash";

__attribute__((constructor))
static void GHTConfigInitializeModelOptions(void) {
    GHTModelOptions = @[@"deepseek-v4-flash", @"deepseek-chat"];
}

static NSString * const kGHTDefaultsSuite = @"com.muzappar.ghtrans.prefs";
static NSString * const kGHTKeychainAccount = @"deepseek.api-key";

static NSString *GHTTrimmed(NSString *value) {
    return [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

@interface GHTConfig ()
@property (nonatomic, strong) NSUserDefaults *defaults;
@end

@implementation GHTConfig

+ (instancetype)shared {
    static GHTConfig *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _defaults = [[NSUserDefaults alloc] initWithSuiteName:kGHTDefaultsSuite] ?: NSUserDefaults.standardUserDefaults;
        [self applyFactoryDefaults];
        [self reload];
    }
    return self;
}

#pragma mark - Defaults

- (void)applyFactoryDefaults {
    _enabled = YES;
    _autoTranslateOnNavigate = NO;
    _scope = GHTScopePage;
    _ignoreWords = @[
        @"GitHub", @"Actions", @"API", @"CLI", @"SDK", @"JSON", @"YAML",
        @"macOS", @"iOS", @"Linux", @"Windows", @"HTTP", @"HTTPS", @"SSH", @"URL", @"Copilot"
    ];
    _ignorePages = @[];
    _targetLanguage = @"zh-Hans";
    _baseURL = @"https://api.deepseek.com";
    _model = GHTModelDefault;
    _timeout = 25.0;
    _maxRetries = 2;
    _cacheEnabled = YES;
    _cacheTTLDays = 30;
    _apiKey = @"";
    _lastError = nil;
}

#pragma mark - Load / Save

- (void)reload {
    NSUserDefaults *d = self.defaults;

    if ([d objectForKey:@"enabled"]) _enabled = [d boolForKey:@"enabled"];
    if ([d objectForKey:@"autoTranslateOnNavigate"]) _autoTranslateOnNavigate = [d boolForKey:@"autoTranslateOnNavigate"];
    if ([d objectForKey:@"scope"]) _scope = (GHTScope)[d integerForKey:@"scope"];
    if ([d objectForKey:@"ignoreWords"]) _ignoreWords = [self sanitizedList:[d arrayForKey:@"ignoreWords"]];
    if ([d objectForKey:@"ignorePages"]) _ignorePages = [self sanitizedList:[d arrayForKey:@"ignorePages"]];
    if ([d objectForKey:@"targetLanguage"]) _targetLanguage = [d stringForKey:@"targetLanguage"];
    if ([d objectForKey:@"baseURL"]) _baseURL = [d stringForKey:@"baseURL"];
    if ([d objectForKey:@"model"]) _model = [d stringForKey:@"model"];
    if ([d objectForKey:@"timeout"]) _timeout = [d doubleForKey:@"timeout"];
    if ([d objectForKey:@"maxRetries"]) _maxRetries = [d integerForKey:@"maxRetries"];
    if ([d objectForKey:@"cacheEnabled"]) _cacheEnabled = [d boolForKey:@"cacheEnabled"];
    if ([d objectForKey:@"cacheTTLDays"]) _cacheTTLDays = [d integerForKey:@"cacheTTLDays"];
    if ([d objectForKey:@"lastError"]) _lastError = [d stringForKey:@"lastError"];

    NSString *secret = [GHTKeychain secretForAccount:kGHTKeychainAccount];
    _apiKey = secret ?: @"";

    [self clampValues];
}

- (NSArray<NSString *> *)sanitizedList:(NSArray *)raw {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (id item in raw) {
        if (![item isKindOfClass:NSString.class]) continue;
        NSString *line = GHTTrimmed(item);
        if (line.length == 0 || [line hasPrefix:@"#"]) continue;
        [out addObject:line];
    }
    return out.copy;
}

- (void)clampValues {
    // 仅英译中：目标语言固定为简体中文，不开放其他语言选项。
    _targetLanguage = @"zh-Hans";
    // 翻译范围固定整页（原生视图树 + WKWebView DOM），不开放范围参数。
    _scope = GHTScopePage;

    if (![_baseURL isKindOfClass:NSString.class] || _baseURL.length == 0) {
        _baseURL = @"https://api.deepseek.com";
    }
    // 模型仅允许列表中的选项。
    if (![_model isKindOfClass:NSString.class] ||
        ![GHTModelOptions containsObject:_model]) {
        _model = GHTModelDefault;
    }
    _timeout = MIN(120.0, MAX(5.0, _timeout));
    _maxRetries = MIN(5, MAX(0, _maxRetries));
    _cacheTTLDays = MIN(365, MAX(1, _cacheTTLDays));
    if (_scope < GHTScopeVisible || _scope > GHTScopeChrome) _scope = GHTScopeVisible;
    if (![_ignoreWords isKindOfClass:NSArray.class]) _ignoreWords = @[];
    if (![_ignorePages isKindOfClass:NSArray.class]) _ignorePages = @[];
}

- (void)persist {
    [self clampValues];
    NSUserDefaults *d = self.defaults;
    [d setBool:self.enabled forKey:@"enabled"];
    [d setBool:self.autoTranslateOnNavigate forKey:@"autoTranslateOnNavigate"];
    [d setInteger:self.scope forKey:@"scope"];
    [d setObject:self.ignoreWords forKey:@"ignoreWords"];
    [d setObject:self.ignorePages forKey:@"ignorePages"];
    [d setObject:self.targetLanguage forKey:@"targetLanguage"];
    [d setObject:self.baseURL forKey:@"baseURL"];
    [d setObject:self.model forKey:@"model"];
    [d setDouble:self.timeout forKey:@"timeout"];
    [d setInteger:self.maxRetries forKey:@"maxRetries"];
    [d setBool:self.cacheEnabled forKey:@"cacheEnabled"];
    [d setInteger:self.cacheTTLDays forKey:@"cacheTTLDays"];
    if (self.lastError) [d setObject:self.lastError forKey:@"lastError"];
    else [d removeObjectForKey:@"lastError"];
    [d synchronize];

    [NSNotificationCenter.defaultCenter postNotificationName:GHTConfigDidChangeNotification object:self];
}

- (void)resetToDefaults {
    [self.defaults removePersistentDomainForName:kGHTDefaultsSuite];
    [GHTKeychain removeSecretForAccount:kGHTKeychainAccount];
    [self applyFactoryDefaults];
    [self persist];
}

#pragma mark - API Key

- (void)setApiKey:(NSString *)apiKey {
    NSString *trimmed = GHTTrimmed(apiKey ?: @"");
    _apiKey = trimmed;
    if (trimmed.length > 0) {
        [GHTKeychain setSecret:trimmed forAccount:kGHTKeychainAccount];
    } else {
        [GHTKeychain removeSecretForAccount:kGHTKeychainAccount];
    }
}

#pragma mark - Ignore rules

- (BOOL)isPageIgnored:(NSString *)signature {
    if (signature.length == 0) return NO;
    NSString *title = signature;
    NSRange bar = [signature rangeOfString:@"|"];
    if (bar.location != NSNotFound) {
        title = [signature substringFromIndex:bar.location + 1];
    }

    for (NSString *raw in self.ignorePages) {
        NSString *pattern = GHTTrimmed(raw);
        if (pattern.length == 0) continue;

        // /regex/ 形式
        if (pattern.length >= 2 && [pattern hasPrefix:@"/"] && [pattern hasSuffix:@"/"]) {
            NSString *body = [pattern substringWithRange:NSMakeRange(1, pattern.length - 2)];
            NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:body
                                                                               options:NSRegularExpressionCaseInsensitive
                                                                                 error:NULL];
            if (re && [re firstMatchInString:signature options:0 range:NSMakeRange(0, signature.length)]) {
                return YES;
            }
            continue;
        }

        // glob 形式
        if ([pattern containsString:@"*"] || [pattern containsString:@"?"]) {
            const char *cPattern = pattern.UTF8String;
            if (fnmatch(cPattern, signature.UTF8String, FNM_CASEFOLD) == 0) return YES;
            if (fnmatch(cPattern, title.UTF8String, FNM_CASEFOLD) == 0) return YES;
            continue;
        }

        // 普通子串
        if ([signature rangeOfString:pattern options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
        if ([title rangeOfString:pattern options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    }
    return NO;
}

- (NSString *)ignoreSignature {
    NSArray *sorted = [self.ignoreWords sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    NSString *joined = [sorted componentsJoinedByString:@"\x01"];
    return [[GHTLanguage sha256Hex:joined ?: @""] substringToIndex:16];
}

@end
