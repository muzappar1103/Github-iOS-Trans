//
//  GHTRuntime.h
//  GHTrans
//
//  运行时钩子与「正在应用译文」重入保护。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString * const GHTVersionString;
FOUNDATION_EXPORT NSString * const GHTTargetBundleID;

/// 在修改 UILabel 文本前后调用，避免钩子把中文再次送去翻译。
void GHTBeginApply(void);
void GHTEndApply(void);
BOOL GHTIsApplying(void);

NS_ASSUME_NONNULL_END
