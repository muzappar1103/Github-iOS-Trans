//
//  GHTFloatBall.h
//  GHTrans
//
//  全屏可拖动悬浮球 + 液态水滴形变。取代原导航栏注入方案。
//  单击 = 翻译/恢复切换；长按 = 打开设置；拖动 = 移动并吸附最近边缘。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 悬浮球 window 的 tag，供 GHTWindowManager.isPluginWindow: 识别。
FOUNDATION_EXPORT const NSInteger GHTFloatWindowTag;

@interface GHTFloatBall : NSObject

/// 应用启动后由 Runtime 调用。幂等，scene 未就绪时会自动重试。
+ (void)installIfNeeded;

/// 翻译状态变化时由 Translator 调用：刷新描边颜色 / 旋转动画。
+ (void)refreshState;

/// 诊断用：模拟一次单击。
+ (BOOL)triggerTapProgrammatically;

@end

NS_ASSUME_NONNULL_END
