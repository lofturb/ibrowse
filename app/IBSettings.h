#import <Foundation/Foundation.h>

extern NSString *const IBSettingsDidChangeNotification;
extern NSString *const IBSettingsKeyBlockAds;
extern NSString *const IBSettingsKeyBlockTrackers;
extern NSString *const IBSettingsKeyCompatibility;
extern NSString *const IBSettingsKeyDesktopUA;
extern NSString *const IBSettingsKeyPrivate;
extern NSString *const IBSettingsKeyRelayEnabled;
extern NSString *const IBSettingsKeyRelayBaseURL;
extern NSString *const IBSettingsKeyRemoteEnabled;
extern NSString *const IBSettingsKeyRemoteServer;
extern NSString *const IBSettingsKeySearchEngine;
extern NSString *const IBSettingsKeyRestoreSession;

@interface IBSettings : NSObject

+ (instancetype)sharedSettings;

@property (nonatomic, assign) BOOL blockAds;
@property (nonatomic, assign) BOOL blockTrackers;
@property (nonatomic, assign) BOOL compatibilityMode;
@property (nonatomic, assign) BOOL desktopUserAgent;
@property (nonatomic, assign) BOOL privateMode;
@property (nonatomic, assign) BOOL relayEnabled;
@property (nonatomic, assign) BOOL remoteEnabled;
@property (nonatomic, assign) BOOL restoreSession;

@property (nonatomic, copy) NSString *relayBaseURL;
/* Dirección del PC con el servidor remoto: "192.168.0.198:8099" o "http://192.168.0.198:8099". */
@property (nonatomic, copy) NSString *remoteServer;
@property (nonatomic, copy) NSString *searchEngine;
@property (nonatomic, readonly) NSString *remoteServerHost;
@property (nonatomic, readonly) NSInteger remoteServerPort;

- (NSString *)searchEngineName;
- (NSArray *)searchEngineChoices;
- (NSString *)userAgentString;
- (BOOL)isRelayConfigured;
- (BOOL)isRemoteConfigured;

@end
