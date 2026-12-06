//
//  GHTSettingsWindow.h
//  GHTrans
//
//  独立悬浮设置窗口：不依赖 GitHub 自身的 modal 栈。
//  仅由 com.github.stormbreaker.prod 进程加载。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface GHTSettingsWindow : UIWindow
@end

@interface GHTWindowManager : NSObject

+ (nullable UIWindow *)hostWindow;
+ (nullable UIWindow *)activeOverlayWindow;

+ (void)presentSettings;
+ (void)presentSettingsWithMorphFromBallFrame:(CGRect)ballFrame ballColor:(UIColor *)color;
+ (void)dismissSettings;
+ (BOOL)isSettingsVisible;

/// 设置窗口 / HUD 等插件自有窗口，扫描与翻译时必须排除。
+ (BOOL)isPluginWindow:(nullable UIWindow *)window;

@end

NS_ASSUME_NONNULL_END
