//
//  GHTSettingsViewController.h
//  GHTrans
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface GHTSettingsViewController : UIViewController

/// 在 viewDidAppear 前调用：让设置面板以「球 morph → 底部 sheet」方式进入。
/// @param ballFrame 球在 window 坐标系的 frame（小圆形）
/// @param ballColor 球的主色（橙黄渐变基色）
- (void)prepareForMorphEnterFromBallFrame:(CGRect)ballFrame ballColor:(UIColor *)color;

@end

NS_ASSUME_NONNULL_END
