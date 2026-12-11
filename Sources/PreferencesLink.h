#import <Foundation/Foundation.h>
#include <stdint.h>

typedef NS_ENUM(int32_t, PreferencesMessageType) {
    PreferencesNoMessage,
    PreferencesShow,
    PreferencesShowAbout,
    PreferencesBrightness,
    PreferencesPowerState,
    PreferencesSetPower,
    PreferencesRevokePower,
    PreferencesPowerError,
    PreferencesCommitEditing,
    PreferencesEditingCommitted,
};

typedef NS_OPTIONS(int32_t, PreferencesPowerStateFlags) {
    PreferencesPowerEnabled = 1 << 0,
    PreferencesPowerAuthorized = 1 << 1,
    PreferencesPowerLocked = 1 << 2,
};

typedef NS_ENUM(int32_t, PreferencesPowerErrorReason) {
    PreferencesPowerUnavailable,
    PreferencesPowerInstallFailed,
    PreferencesPowerRevokeFailed,
};

@interface PreferencesLink : NSObject
// Takes ownership of the socket. All callbacks run on the main queue.
- (instancetype)initWithSocket:(int)socket
                       receive:(void (^)(PreferencesMessageType, int32_t))receive
                        closed:(dispatch_block_t)closed;
- (BOOL)send:(PreferencesMessageType)type value:(int32_t)value;
@end

void RunPreferences(void);
