//
//  GHTWebTranslator.h
//  GHTrans
//
//  WKWebView DOM 翻译：GitHub Release 正文由 MarkdownWebView 承载，
//  原生视图树只能看到容器，必须在 DOM 层替换文本节点。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@class GHTConfig;

@interface GHTWebTranslator : NSObject

+ (instancetype)shared;

- (BOOL)hasTranslatableWebContent;
- (BOOL)isTranslatedForPage:(NSString *)pageSignature;
- (BOOL)hasAnyTranslatedPages;

- (void)translatePage:(NSString *)pageSignature
               config:(GHTConfig *)config
           completion:(void (^)(NSUInteger translatedCount, NSError * _Nullable error))completion;

- (void)restorePage:(NSString *)pageSignature;
- (void)restoreAll;

/// 诊断（仅测试构建调用）：实际执行采集 JS 并汇报节点数/样本/缓存状态。
- (void)runCollectionDiagnostics:(void (^)(NSString *summary))completion;

@end

NS_ASSUME_NONNULL_END
