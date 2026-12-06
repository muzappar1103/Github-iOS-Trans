//
//  GHTRegistry.h
//  GHTrans
//
//  弱引用登记被翻译的 UILabel 与原文快照，支持完整还原。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@class GHTRichTextPlan;

@interface GHTTextItem : NSObject
@property (nonatomic, weak, nullable) UILabel *label;
@property (nonatomic, weak, nullable) UITextView *textView;
@property (nonatomic, readonly, nullable) UIView *targetView;
@property (nonatomic, copy) NSString *plainText;
@property (nonatomic, strong, nullable) NSAttributedString *sourceAttributed;
@property (nonatomic, strong, nullable) UIFont *sourceFont;
@property (nonatomic, strong, nullable) UIColor *sourceColor;
@property (nonatomic, strong, nullable) GHTRichTextPlan *plan;
@property (nonatomic, copy) NSString *apiText;
@property (nonatomic, copy) NSString *pageSignature;
@property (nonatomic, assign) BOOL usesPlainText;
@property (nonatomic, assign) BOOL translated;
@end

@interface GHTRegistry : NSObject

+ (instancetype)shared;

/// 登记一个新的文本项；若同一 label 已有未翻译记录则更新快照，已翻译则保留原记录。
- (GHTTextItem *)adoptItem:(GHTTextItem *)item;

- (nullable GHTTextItem *)itemForLabel:(UILabel *)label;
- (nullable GHTTextItem *)itemForView:(UIView *)view;
- (NSArray<GHTTextItem *> *)items;

- (void)markTranslated:(GHTTextItem *)item;
- (void)restoreAll;
- (NSArray<GHTTextItem *> *)restoreItemsForPage:(NSString *)pageSignature;
- (void)removeAll;

@end

NS_ASSUME_NONNULL_END
