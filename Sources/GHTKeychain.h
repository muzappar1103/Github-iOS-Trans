//
//  GHTKeychain.h
//  GHTrans
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface GHTKeychain : NSObject

+ (BOOL)setSecret:(NSString *)secret forAccount:(NSString *)account;
+ (nullable NSString *)secretForAccount:(NSString *)account;
+ (BOOL)removeSecretForAccount:(NSString *)account;

@end

NS_ASSUME_NONNULL_END
