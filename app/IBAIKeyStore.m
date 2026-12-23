#import "IBAIKeyStore.h"
#import <Security/Security.h>

static NSString *const IBKeyStoreService = @"com.lofturb.ibrowse.ai";
static NSString *const IBKeyStoreErrorDomain = @"IBrowseAIKeychain";

@implementation IBAIKeyStore

+ (BOOL)isValidProvider:(NSString *)provider {
    return [provider isKindOfClass:[NSString class]] &&
        ([provider isEqualToString:@"deepseek"] || [provider isEqualToString:@"gemini"]);
}

+ (NSMutableDictionary *)baseQueryForProvider:(NSString *)provider {
    if (![self isValidProvider:provider]) { return nil; }
    return [@{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: IBKeyStoreService,
        (__bridge id)kSecAttrAccount: provider
    } mutableCopy];
}

+ (NSString *)keyForProvider:(NSString *)provider {
    NSMutableDictionary *query = [self baseQueryForProvider:provider];
    if (!query) { return nil; }
    query[(__bridge id)kSecReturnData] = @YES;
    query[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;

    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    if (status != errSecSuccess || !result) { return nil; }

    NSData *data = (__bridge_transfer NSData *)result;
    NSString *value = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    return value.length ? value : nil;
}

+ (BOOL)hasKeyForProvider:(NSString *)provider {
    NSString *key = [self keyForProvider:provider];
    return key.length > 0;
}

+ (BOOL)setKey:(NSString *)key
   forProvider:(NSString *)provider
         error:(NSError **)error {
    NSMutableDictionary *query = [self baseQueryForProvider:provider];
    if (!query) {
        if (error) {
            *error = [NSError errorWithDomain:IBKeyStoreErrorDomain
                                         code:1
                                     userInfo:@{NSLocalizedDescriptionKey:
                                                    @"Proveedor de IA no válido."}];
        }
        return NO;
    }

    NSString *clean = [key isKindOfClass:[NSString class]]
        ? [key stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
        : @"";
    if (clean.length == 0) {
        if (error) {
            *error = [NSError errorWithDomain:IBKeyStoreErrorDomain
                                         code:2
                                     userInfo:@{NSLocalizedDescriptionKey:
                                                    @"La clave API está vacía."}];
        }
        return NO;
    }

    NSData *data = [clean dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *attributes = @{
        (__bridge id)kSecValueData: data,
        (__bridge id)kSecAttrAccessible: (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    };

    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)query,
                                    (__bridge CFDictionaryRef)attributes);
    if (status == errSecItemNotFound) {
        NSMutableDictionary *insert = [query mutableCopy];
        [insert addEntriesFromDictionary:attributes];
        status = SecItemAdd((__bridge CFDictionaryRef)insert, NULL);
    }

    if (status != errSecSuccess) {
        if (error) {
            *error = [NSError errorWithDomain:IBKeyStoreErrorDomain
                                         code:(NSInteger)status
                                     userInfo:@{NSLocalizedDescriptionKey:
                                                    @"No se pudo guardar la clave en el Llavero del iPad."}];
        }
        return NO;
    }
    return YES;
}

+ (BOOL)deleteKeyForProvider:(NSString *)provider {
    NSMutableDictionary *query = [self baseQueryForProvider:provider];
    if (!query) { return NO; }
    OSStatus status = SecItemDelete((__bridge CFDictionaryRef)query);
    return status == errSecSuccess || status == errSecItemNotFound;
}

@end
