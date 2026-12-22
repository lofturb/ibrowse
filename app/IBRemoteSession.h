#import <UIKit/UIKit.h>

@class IBRemoteSession;

@protocol IBRemoteSessionDelegate <NSObject>
@optional
- (void)remoteSessionDidBecomeReady:(IBRemoteSession *)session;
- (void)remoteSession:(IBRemoteSession *)session didFailWithError:(NSString *)message;
- (void)remoteSessionDidDisconnect:(IBRemoteSession *)session;
- (void)remoteSession:(IBRemoteSession *)session didReceiveMessage:(NSDictionary *)message;
- (void)remoteSession:(IBRemoteSession *)session
      didReceiveImage:(UIImage *)image
               width:(CGFloat)width
              height:(CGFloat)height
             forTabId:(NSString *)tabId;
@end

/*
 * Cliente TCP del protocolo IBRP (IBrowse Remote Protocol).
 * Una sola conexion con el servidor del PC comparte todas las pestanas.
 */
@interface IBRemoteSession : NSObject

+ (instancetype)sharedSession;

@property (nonatomic, weak) id<IBRemoteSessionDelegate> delegate;
@property (nonatomic, assign) NSInteger viewportWidth;
@property (nonatomic, assign) NSInteger viewportHeight;
@property (nonatomic, readonly, getter=isReady) BOOL ready;
@property (nonatomic, readonly, getter=isConnecting) BOOL connecting;

- (void)connectToHost:(NSString *)host port:(NSInteger)port;
- (void)disconnect;
- (void)resizeToWidth:(NSInteger)width height:(NSInteger)height;

- (void)sendCommand:(NSDictionary *)command;
- (void)openURL:(NSString *)url reqId:(NSString *)reqId;
- (void)selectTab:(NSString *)tabId;
- (void)closeTab:(NSString *)tabId;
- (void)navigateTab:(NSString *)tabId toURL:(NSString *)url;
- (void)backTab:(NSString *)tabId;
- (void)forwardTab:(NSString *)tabId;
- (void)reloadTab:(NSString *)tabId;
- (void)stopTab:(NSString *)tabId;
- (void)tapTab:(NSString *)tabId x:(CGFloat)x y:(CGFloat)y;
- (void)scrollTab:(NSString *)tabId x:(CGFloat)x y:(CGFloat)y
                dx:(CGFloat)dx dy:(CGFloat)dy;
- (void)textTab:(NSString *)tabId value:(NSString *)value;
- (void)keyTab:(NSString *)tabId key:(NSString *)key;
- (void)blurTab:(NSString *)tabId;
- (void)readerTab:(NSString *)tabId reqId:(NSString *)reqId;

@end
