//
//  GHTConfig.h
//  GHTrans
//
//  设置模型：默认值、持久化、忽略规则、颜色解析。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSNotificationName const GHTConfigDidChangeNotification;

typedef NS_ENUM(NSInteger, GHTScope) {
    GHTScopeVisible = 0,   // 仅当前屏幕可见文本
    GHTScopePage    = 1,   // 当前视图树全部文本（含已创建但离屏的单元格）
    GHTScopeChrome  = 2,   // 仅导航栏 / 标签栏
};

/// 可选模型（设置面板以列表形式选择）。
/// 在 GHTConfig.m 的 constructor 中初始化；外部读取，不要重新赋值。
FOUNDATION_EXPORT NSArray<NSString *> * GHTModelOptions;
FOUNDATION_EXPORT NSString * const GHTModelDefault;

@interface GHTConfig : NSObject

@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) BOOL autoTranslateOnNavigate;
@property (nonatomic, assign) GHTScope scope;
@property (nonatomic, copy) NSArray<NSString *> *ignoreWords;
@property (nonatomic, copy) NSArray<NSString *> *ignorePages;
@property (nonatomic, copy) NSString *targetLanguage;
@property (nonatomic, copy) NSString *baseURL;
@property (nonatomic, copy) NSString *model;
@property (nonatomic, assign) NSTimeInterval timeout;     // 5 – 120s
@property (nonatomic, assign) NSInteger maxRetries;       // 0 – 5
@property (nonatomic, assign) BOOL cacheEnabled;
@property (nonatomic, assign) NSInteger cacheTTLDays;      // 1 – 365
@property (nonatomic, copy, nullable) NSString *apiKey;   // 实际落 Keychain
@property (nonatomic, copy, nullable) NSString *lastError;

+ (instancetype)shared;

- (void)reload;
- (void)persist;
- (void)resetToDefaults;

- (BOOL)isPageIgnored:(nullable NSString *)signature;
- (NSString *)ignoreSignature;

@end

NS_ASSUME_NONNULL_END
