//
//  GHTLog.h
//  GHTrans
//
//  统一日志：不输出 API Key，不输出完整原文；仅输出计数、错误码与页面类名。
//

#import <Foundation/Foundation.h>
#import <dispatch/dispatch.h>
#import <os/log.h>

static inline os_log_t GHTLogChannel(void) {
    static os_log_t channel;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        channel = os_log_create("com.muzappar.ghtrans", "tweak");
    });
    return channel;
}

#define GHTLogInfo(fmt, ...)  os_log_info(GHTLogChannel(), "[GHTrans] " fmt, ##__VA_ARGS__)
#define GHTLogError(fmt, ...) os_log_error(GHTLogChannel(), "[GHTrans] " fmt, ##__VA_ARGS__)
