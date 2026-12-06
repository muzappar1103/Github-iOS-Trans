//
//  GHTHUD.h
//  GHTrans
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface GHTHUD : NSObject

+ (void)showProgress:(NSString *)text;
+ (void)updateProgress:(NSString *)text;
+ (void)toast:(NSString *)text;
+ (void)hide;

@end

NS_ASSUME_NONNULL_END
