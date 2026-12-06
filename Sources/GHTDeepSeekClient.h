//
//  GHTDeepSeekClient.h
//  GHTrans
//
//  DeepSeek（OpenAI 兼容 Chat Completions）客户端：
//  分片、串行请求、指数退避、错误分类、部分成功。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class GHTConfig;

FOUNDATION_EXPORT NSString * const GHTAPIErrorDomain;

typedef NS_ENUM(NSInteger, GHTAPIErrorCode) {
    GHTAPIErrorMissingKey = 1001,
    GHTAPIErrorInvalidConfig = 1002,
    GHTAPIErrorUnauthorized = 1003,
    GHTAPIErrorInsufficientBalance = 1004,
    GHTAPIErrorRateLimited = 1005,
    GHTAPIErrorServer = 1006,
    GHTAPIErrorTimeout = 1007,
    GHTAPIErrorBadResponse = 1008,
    GHTAPIErrorNetwork = 1009,
    GHTAPIErrorCancelled = 1010,
};

@interface GHTDeepSeekClient : NSObject

- (instancetype)initWithConfig:(GHTConfig *)config;

/// texts 传入 API 文本（可能含 ⟦L0⟧ 占位符）；返回 原文 -> 译文。
/// 部分分片失败时仍返回已成功的结果，并通过 error 报告首个错误。
- (void)translateTexts:(NSArray<NSString *> *)texts
              progress:(nullable void (^)(NSInteger completed, NSInteger total))progress
            completion:(void (^)(NSDictionary<NSString *, NSString *> *translations, NSError * _Nullable error))completion;

- (void)testConnection:(void (^)(BOOL success, NSString *message))completion;

- (void)cancel;

@end

NS_ASSUME_NONNULL_END
