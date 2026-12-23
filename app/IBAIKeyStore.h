#import <Foundation/Foundation.h>

/* Guarda las claves API en el Llavero del iPad. Nunca se escriben en disco
   ni se devuelven al WebView una vez guardadas. */
@interface IBAIKeyStore : NSObject

+ (BOOL)hasKeyForProvider:(NSString *)provider;
+ (NSString *)keyForProvider:(NSString *)provider;
+ (BOOL)setKey:(NSString *)key
  forProvider:(NSString *)provider
        error:(NSError **)error;
+ (BOOL)deleteKeyForProvider:(NSString *)provider;

@end
