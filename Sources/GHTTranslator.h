//
//  GHTTranslator.h
//  GHTrans
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface GHTTranslator : NSObject

+ (instancetype)shared;

@property (nonatomic, readonly) BOOL active;
@property (nonatomic, readonly) BOOL processing;

- (void)translateCurrentPage;
- (void)restore;

/// 单击图标：当前页已翻译则恢复英文，否则翻译当前页。
- (void)toggleCurrentPageTranslation;
- (BOOL)isCurrentPageTranslated;
- (BOOL)isPageSuppressed:(NSString *)signature;

/// 设置面板关闭时调用：若参数变化，按新样式重放（优先命中缓存）。
- (void)refreshForCurrentSettings;

/// UILabel 钩子快速路径（仅就地覆盖模式）。
- (nullable NSString *)translatedPlainTextForSource:(NSString *)text;
- (nullable NSAttributedString *)translatedAttributedForSource:(NSString *)text;

/// 会话期间观察新出现的英文文本，防抖后增量翻译。
- (void)observeLabel:(UILabel *)label plainText:(nullable NSString *)text;
- (void)observeTextView:(UITextView *)textView plainText:(nullable NSString *)text;

/// 由 Runtime 的 setText 钩子调用：检测页面签名变化，触发「切页自动翻译」。
/// 内部 0.5s 节流 + 0.6s 延迟二次确认，避免快速切页时频繁发请求。
- (void)maybeAutoTranslate;

@end

NS_ASSUME_NONNULL_END
