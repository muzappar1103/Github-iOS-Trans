//
//  GHTHUD.m
//  GHTrans
//

#import "GHTHUD.h"
#import "GHTSettingsWindow.h"
#import <QuartzCore/QuartzCore.h>

static const NSInteger kGHTHUDViewTag = 0x47485448; // 'GHTH'

static UIVisualEffectView *sContainer;
static UILabel *sLabel;
static UIActivityIndicatorView *sSpinner;
static NSUInteger sHideToken = 0;
static BOOL sProgressMode = NO;

@implementation GHTHUD

+ (void)ensureHUD {
    UIWindow *host = [GHTWindowManager activeOverlayWindow] ?: [GHTWindowManager hostWindow];
    if (!host) return;

    if (sContainer && sContainer.window != host) {
        [sContainer removeFromSuperview];
        sContainer = nil;
        sLabel = nil;
        sSpinner = nil;
    }
    if (sContainer) {
        [host bringSubviewToFront:sContainer];
        return;
    }

    UIVisualEffectView *container = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterialDark]];
    container.translatesAutoresizingMaskIntoConstraints = NO;
    container.layer.cornerRadius = 14.0;
    container.layer.masksToBounds = YES;
    container.userInteractionEnabled = NO;
    container.tag = kGHTHUDViewTag;
    container.alpha = 0.0;
    container.hidden = YES;

    UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    spinner.translatesAutoresizingMaskIntoConstraints = NO;
    spinner.color = UIColor.whiteColor;
    spinner.hidesWhenStopped = YES;

    UILabel *label = [UILabel new];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.textColor = UIColor.whiteColor;
    label.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
    label.numberOfLines = 0;
    label.textAlignment = NSTextAlignmentCenter;

    // StackView 布局：spinner 隐藏（toast 模式）时标签自动居中，
    // 进度模式则整体（spinner + 文案）水平居中。
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[spinner, label]];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    row.axis = UILayoutConstraintAxisHorizontal;
    row.alignment = UIStackViewAlignmentCenter;
    row.spacing = 8.0;

    UIView *content = container.contentView;
    [content addSubview:row];

    // 必须先加入宿主视图，再激活跨视图约束；否则会抛
    // "no common ancestor" NSGenericException 并终止应用。
    [host addSubview:container];

    UILayoutGuide *margins = content.layoutMarginsGuide;
    NSLayoutConstraint *maxWidth = [row.widthAnchor constraintLessThanOrEqualToAnchor:content.widthAnchor
                                                                            constant:-28];
    maxWidth.priority = UILayoutPriorityRequired - 1;

    [NSLayoutConstraint activateConstraints:@[
        [container.centerXAnchor constraintEqualToAnchor:host.centerXAnchor],
        [container.bottomAnchor constraintEqualToAnchor:host.safeAreaLayoutGuide.bottomAnchor constant:-28],
        [container.widthAnchor constraintLessThanOrEqualToAnchor:host.widthAnchor multiplier:0.9],

        [row.centerYAnchor constraintEqualToAnchor:content.centerYAnchor],
        [row.centerXAnchor constraintEqualToAnchor:content.centerXAnchor],
        [row.leadingAnchor constraintGreaterThanOrEqualToAnchor:margins.leadingAnchor],
        [row.trailingAnchor constraintLessThanOrEqualToAnchor:margins.trailingAnchor],
        maxWidth,
        [row.topAnchor constraintGreaterThanOrEqualToAnchor:content.topAnchor constant:10],
        [row.bottomAnchor constraintLessThanOrEqualToAnchor:content.bottomAnchor constant:-10],
    ]];

    sContainer = container;
    sLabel = label;
    sSpinner = spinner;
}

+ (void)showProgress:(NSString *)text {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self ensureHUD];
        if (!sContainer) return;
        sHideToken++;
        sProgressMode = YES;
        sLabel.text = text;
        [sSpinner startAnimating];
        sContainer.hidden = NO;
        [UIView animateWithDuration:0.15 animations:^{
            sContainer.alpha = 1.0;
        }];
    });
}

+ (void)updateProgress:(NSString *)text {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!sContainer || !sProgressMode) return;
        sLabel.text = text;
    });
}

+ (void)toast:(NSString *)text {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self ensureHUD];
        if (!sContainer) return;

        sProgressMode = NO;
        [sSpinner stopAnimating];
        sLabel.text = text ?: @"";
        sContainer.hidden = NO;
        [UIView animateWithDuration:0.15 animations:^{
            sContainer.alpha = 1.0;
        }];

        NSUInteger token = ++sHideToken;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (token != sHideToken) return;
            [self hide];
        });
    });
}

+ (void)hide {
    dispatch_async(dispatch_get_main_queue(), ^{
        sHideToken++;
        if (!sContainer) return;
        [UIView animateWithDuration:0.2 animations:^{
            sContainer.alpha = 0.0;
        } completion:^(BOOL finished) {
            sContainer.hidden = YES;
            sProgressMode = NO;
            [sSpinner stopAnimating];
        }];
    });
}

@end
