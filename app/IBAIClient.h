#import <Foundation/Foundation.h>

typedef void (^IBAIDeltaHandler)(NSString *text, NSString *reasoning);
typedef void (^IBAIDoneHandler)(NSString *finishReason);
typedef void (^IBAIErrorHandler)(NSString *message, NSInteger statusCode);
typedef void (^IBAIModelsCompletion)(NSArray *models, NSString *errorMessage);

/* Cliente HTTP nativo para las APIs oficiales de DeepSeek y Gemini.
   No usa servidores propios: habla directamente con el proveedor mediante
   NSURLSession y entrega el texto en streaming según llega (SSE). */
@interface IBAIClient : NSObject

@property (nonatomic, readonly, getter=isStreaming) BOOL streaming;

- (void)streamChatForProvider:(NSString *)provider
                        model:(NSString *)model
                     messages:(NSArray *)messages
                       apiKey:(NSString *)apiKey
                      onDelta:(IBAIDeltaHandler)onDelta
                       onDone:(IBAIDoneHandler)onDone
                      onError:(IBAIErrorHandler)onError;
- (void)cancel;

+ (void)fetchModelsForProvider:(NSString *)provider
                        apiKey:(NSString *)apiKey
                    completion:(IBAIModelsCompletion)completion;

+ (NSArray *)defaultModelsForProvider:(NSString *)provider;
+ (NSString *)providerDisplayName:(NSString *)provider;
+ (NSString *)userAgent;

@end
