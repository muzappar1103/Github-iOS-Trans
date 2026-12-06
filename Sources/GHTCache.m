//
//  GHTCache.m
//  GHTrans
//

#import "GHTCache.h"
#import "GHTConfig.h"

static const NSUInteger kGHTMaxCacheEntries = 6000;

@interface GHTCache ()
@property (nonatomic, strong) NSCache<NSString *, NSString *> *memory;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *disk;
@property (nonatomic, strong) dispatch_queue_t ioQueue;
@property (nonatomic, copy) NSString *diskPath;
@property (nonatomic, assign) BOOL loaded;
@property (nonatomic, assign) BOOL saveScheduled;
@property (nonatomic, assign) NSUInteger hits;
@property (nonatomic, assign) NSUInteger misses;
@end

@implementation GHTCache

+ (instancetype)shared {
    static GHTCache *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _memory = [[NSCache alloc] init];
        _memory.countLimit = 4000;
        _disk = [NSMutableDictionary dictionary];
        _ioQueue = dispatch_queue_create("com.muzappar.ghtrans.cache", DISPATCH_QUEUE_SERIAL);
        dispatch_queue_set_specific(_ioQueue, "com.muzappar.ghtrans.cache", (__bridge void *)self, NULL);

        NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
        NSString *dir = [caches stringByAppendingPathComponent:@"GHTrans"];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:NULL];
        _diskPath = [dir stringByAppendingPathComponent:@"translations.json"];
    }
    return self;
}

#pragma mark - Load / Save

- (void)ensureLoaded {
    @synchronized (self) {
        if (self.loaded) return;
        self.loaded = YES;

        NSData *data = [NSData dataWithContentsOfFile:self.diskPath];
        if (!data) return;

        NSError *error = nil;
        id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
        if (![json isKindOfClass:NSDictionary.class]) return;

        id entries = ((NSDictionary *)json)[@"entries"];
        if ([entries isKindOfClass:NSDictionary.class]) {
            self.disk = [entries mutableCopy];
        } else if ([json isKindOfClass:NSDictionary.class] &&
                   ((NSDictionary *)json).count > 0 &&
                   !((NSDictionary *)json)[@"version"]) {
            // 兼容早期直接以 key -> translation 存储的格式
            self.disk = [json mutableCopy];
        }
    }
}

- (void)scheduleSave {
    if (self.saveScheduled) return;
    self.saveScheduled = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        GHTCache *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.saveScheduled = NO;
        [strongSelf flush];
    });
}

- (void)flush {
    [self ensureLoaded];

    NSMutableDictionary *snapshot;
    @synchronized (self) {
        [self evictIfNeededLocked];
        snapshot = [NSMutableDictionary dictionaryWithCapacity:self.disk.count];
        [self.disk enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSDictionary *obj, BOOL *stop) {
            snapshot[key] = obj;
        }];
    }

    NSString *path = self.diskPath;
    NSDictionary *payload = @{@"version": @1, @"entries": snapshot};
    dispatch_async(self.ioQueue, ^{
        NSError *error = nil;
        NSData *data = [NSJSONSerialization dataWithJSONObject:payload options:0 error:&error];
        if (!data) return;
        [data writeToFile:path atomically:YES];
    });
}

- (void)evictIfNeededLocked {
    if (self.disk.count <= kGHTMaxCacheEntries) return;

    NSArray<NSString *> *keys = [self.disk keysSortedByValueUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSTimeInterval ta = [a[@"at"] doubleValue];
        NSTimeInterval tb = [b[@"at"] doubleValue];
        if (ta < tb) return NSOrderedAscending;
        if (ta > tb) return NSOrderedDescending;
        return NSOrderedSame;
    }];

    NSUInteger removeCount = (NSUInteger)(keys.count * 0.2);
    for (NSUInteger i = 0; i < removeCount; i++) {
        [self.disk removeObjectForKey:keys[i]];
    }
}

#pragma mark - Read / Write

- (NSString *)translationForKey:(NSString *)key {
    if (key.length == 0) return nil;

    NSString *memoryHit = [self.memory objectForKey:key];
    if (memoryHit) {
        @synchronized (self) { self.hits++; }
        return memoryHit;
    }

    [self ensureLoaded];

    NSDictionary *entry = nil;
    @synchronized (self) {
        entry = self.disk[key];
    }
    if (![entry isKindOfClass:NSDictionary.class]) {
        @synchronized (self) { self.misses++; }
        return nil;
    }

    NSString *translation = entry[@"t"];
    NSTimeInterval timestamp = [entry[@"at"] doubleValue];
    if (![translation isKindOfClass:NSString.class] || translation.length == 0) {
        @synchronized (self) { self.misses++; }
        return nil;
    }

    NSInteger ttlDays = GHTConfig.shared.cacheTTLDays;
    if (ttlDays <= 0) ttlDays = 30;
    if (timestamp > 0 && ([[NSDate date] timeIntervalSince1970] - timestamp) > ttlDays * 86400.0) {
        @synchronized (self) {
            [self.disk removeObjectForKey:key];
            self.misses++;
        }
        [self scheduleSave];
        return nil;
    }

    [self.memory setObject:translation forKey:key];
    @synchronized (self) { self.hits++; }
    return translation;
}

- (void)setTranslation:(NSString *)translation forKey:(NSString *)key {
    if (translation.length == 0 || key.length == 0) return;
    if (!GHTConfig.shared.cacheEnabled) return;

    [self.memory setObject:translation forKey:key];
    [self ensureLoaded];

    @synchronized (self) {
        self.disk[key] = @{@"t": translation, @"at": @([[NSDate date] timeIntervalSince1970])};
    }
    [self scheduleSave];
}

- (void)removeAll {
    [self.memory removeAllObjects];
    @synchronized (self) {
        [self.disk removeAllObjects];
        self.loaded = YES;
    }
    NSString *path = self.diskPath;
    dispatch_async(self.ioQueue, ^{
        [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
    });
}

#pragma mark - Stats

- (NSUInteger)entryCount {
    [self ensureLoaded];
    @synchronized (self) {
        return self.disk.count;
    }
}

- (NSUInteger)hitCount {
    @synchronized (self) { return self.hits; }
}

- (NSUInteger)missCount {
    @synchronized (self) { return self.misses; }
}

@end
