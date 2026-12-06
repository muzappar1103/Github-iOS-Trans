//
//  GHTScanner.h
//  GHTrans
//
//  视图树扫描：范围过滤、英文启发式、富文本计划、页面签名。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "GHTConfig.h"
#import "GHTRegistry.h"

NS_ASSUME_NONNULL_BEGIN

@interface GHTScanner : NSObject

+ (NSArray<GHTTextItem *> *)scanWithScope:(GHTScope)scope config:(GHTConfig *)config;

+ (nullable GHTTextItem *)itemForLabel:(UILabel *)label config:(GHTConfig *)config;
+ (nullable GHTTextItem *)itemForTextView:(UITextView *)textView config:(GHTConfig *)config;

+ (BOOL)view:(UIView *)view matchesScope:(GHTScope)scope;
+ (BOOL)label:(UILabel *)label matchesScope:(GHTScope)scope;

/// 形如 "GHReleaseViewController|yetone/magpie"，用于忽略页面匹配。
+ (nullable NSString *)pageSignature;

/// 0.4s 节流的页面签名，供增量翻译判断是否切换了页面。
+ (nullable NSString *)cachedPageSignature;

@end

NS_ASSUME_NONNULL_END
