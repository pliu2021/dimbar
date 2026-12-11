#import <Foundation/Foundation.h>

NSDictionary *ReadPowerModes(void);
BOOL SetPowerMode(NSString *source, NSString *setting, NSNumber *mode);
BOOL PowerAuthorizationInstalled(void);
void ChangePowerAuthorization(BOOL install, void (^completion)(BOOL success));
