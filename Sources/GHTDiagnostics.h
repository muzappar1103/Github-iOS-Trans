//
//  GHTDiagnostics.h
//  GHTrans
//
//  设备端诊断：状态日志 + （仅测试构建）Darwin 通知触发。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

void GHTInstallDiagnostics(void);
void GHTWriteDiagnosticState(NSString *event);

NS_ASSUME_NONNULL_END
