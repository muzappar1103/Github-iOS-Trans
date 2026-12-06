//
//  GHTLanguage.h
//  GHTrans
//
//  英文可译判定、CJK 检测、缓存键、忽略词占位符保护。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@class GHTConfig;

@interface GHTLanguage : NSObject

/// 是否值得送去翻译（英文、非代码/URL/版本号/等宽字体/忽略词）。
+ (BOOL)isTranslatableText:(NSString *)text font:(nullable UIFont *)font config:(GHTConfig *)config;

/// 长文本用 NaturalLanguage 判断是否以英文为主；短标签直接放行。
+ (BOOL)isPredominantlyEnglish:(NSString *)text;

+ (BOOL)containsCJK:(NSString *)text;
+ (BOOL)isMonospacedFont:(nullable UIFont *)font;
+ (BOOL)isExactIgnoredWord:(NSString *)text config:(GHTConfig *)config;
+ (BOOL)isLikelyHandleOrRepo:(NSString *)text;

+ (NSString *)sha256Hex:(NSString *)input;
+ (NSString *)cacheKeyForText:(NSString *)text config:(GHTConfig *)config;

/// 把忽略词替换为 ⟦G0⟧ 形式的占位符，避免模型翻译品牌名/术语。
+ (NSString *)protectedText:(NSString *)text
                     config:(GHTConfig *)config
                     tokens:(NSArray<NSDictionary<NSString *, NSString *> *> * _Nullable * _Nullable)tokens;

/// 还原占位符；任一占位符缺失、重复或出现未知占位符时返回 nil。
+ (nullable NSString *)restoredText:(NSString *)text
                             tokens:(NSArray<NSDictionary<NSString *, NSString *> *> *)tokens;

@end

NS_ASSUME_NONNULL_END
