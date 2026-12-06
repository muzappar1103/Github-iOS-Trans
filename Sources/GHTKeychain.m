//
//  GHTKeychain.m
//  GHTrans
//

#import "GHTKeychain.h"
#import <Security/Security.h>

static NSString * const kGHTKeychainService = @"com.muzappar.ghtrans";

@implementation GHTKeychain

+ (NSMutableDictionary *)baseQueryForAccount:(NSString *)account {
    return [@{
        (__bridge NSString *)kSecClass: (__bridge NSString *)kSecClassGenericPassword,
        (__bridge NSString *)kSecAttrService: kGHTKeychainService,
        (__bridge NSString *)kSecAttrAccount: account,
    } mutableCopy];
}

+ (BOOL)setSecret:(NSString *)secret forAccount:(NSString *)account {
    if (account.length == 0) return NO;

    NSMutableDictionary *query = [self baseQueryForAccount:account];
    NSDictionary *attributes = @{
        (__bridge NSString *)kSecValueData: [secret dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData data],
    };

    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)query, (__bridge CFDictionaryRef)attributes);
    if (status == errSecItemNotFound) {
        NSMutableDictionary *insert = [query mutableCopy];
        [insert addEntriesFromDictionary:attributes];
        [insert setObject:(__bridge NSString *)kSecAttrAccessibleAfterFirstUnlock
                   forKey:(__bridge NSString *)kSecAttrAccessible];
        status = SecItemAdd((__bridge CFDictionaryRef)insert, NULL);
    }
    return status == errSecSuccess;
}

+ (NSString *)secretForAccount:(NSString *)account {
    if (account.length == 0) return nil;

    NSMutableDictionary *query = [self baseQueryForAccount:account];
    [query setObject:(__bridge id)kCFBooleanTrue forKey:(__bridge NSString *)kSecReturnData];
    [query setObject:(__bridge NSString *)kSecMatchLimitOne forKey:(__bridge NSString *)kSecMatchLimit];

    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    if (status != errSecSuccess || result == NULL) {
        if (result) CFRelease(result);
        return nil;
    }

    NSData *data = (__bridge_transfer NSData *)result;
    NSString *secret = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    return secret;
}

+ (BOOL)removeSecretForAccount:(NSString *)account {
    if (account.length == 0) return NO;
    NSDictionary *query = [self baseQueryForAccount:account];
    OSStatus status = SecItemDelete((__bridge CFDictionaryRef)query);
    return status == errSecSuccess || status == errSecItemNotFound;
}

@end
