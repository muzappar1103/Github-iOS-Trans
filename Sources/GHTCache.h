//
//  GHTCache.h
//  GHTrans
//
//  两级翻译缓存：NSCache（内存）+ JSON（磁盘，TTL + LRU）。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface GHTCache : NSObject

+ (instancetype)shared;

@property (nonatomic, readonly) NSUInteger entryCount;
@property (nonatomic, readonly) NSUInteger hitCount;
@property (nonatomic, readonly) NSUInteger missCount;

- (nullable NSString *)translationForKey:(NSString *)key;
- (void)setTranslation:(NSString *)translation forKey:(NSString *)key;

- (void)flush;
- (void)removeAll;

@end

NS_ASSUME_NONNULL_END
