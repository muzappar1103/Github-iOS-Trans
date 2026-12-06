//
//  GHTRichText.h
//  GHTrans
//
//  富文本保护：把链接、附件、行内代码替换为 ⟦L0⟧ 占位符，
//  翻译返回后再用原文片段重建，避免链接错位与代码被翻译。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface GHTSegment : NSObject
@property (nonatomic, assign) BOOL isProtected;
@property (nonatomic, copy, nullable) NSString *token;
@property (nonatomic, strong, nullable) NSAttributedString *original;
@end

@interface GHTRichTextPlan : NSObject

@property (nonatomic, copy, readonly) NSString *apiText;

/// 没有任何需要保护的片段时返回 nil，调用方走纯文本路径。
+ (nullable instancetype)planWithAttributedString:(NSAttributedString *)attributed;

/// 用译文重建 attributed string；占位符缺失/重复/未知时返回 nil（调用方应保留英文）。
- (nullable NSAttributedString *)rebuildWithTranslation:(NSString *)translation
                                        baseAttributes:(NSDictionary<NSAttributedStringKey, id> *)baseAttributes;

@end

NS_ASSUME_NONNULL_END
