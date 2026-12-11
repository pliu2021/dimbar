#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <fcntl.h>
#import <malloc/malloc.h>
#import <sys/file.h>
#import <sys/socket.h>
#import <time.h>
#import <unistd.h>

#import "Brightness.h"
#import "PowerMode.h"
#import "PreferencesLink.h"

static NSString *const useLowPowerKey = @"UseLowPowerMode";
static NSString *const targetBrightnessKey = @"TargetBrightnessTenthsOfPercent";
static NSString *const displayKey = @"Display";
static NSString *const brightnessKey = @"Brightness";
static NSString *const powerKey = @"Power";
static const uint64_t wakeDelay = 3000000000;

static NSInteger TargetBrightness(void) {
    return MIN(1000, MAX(0, [NSUserDefaults.standardUserDefaults integerForKey:targetBrightnessKey]));
}

@interface DimBar : NSObject <NSApplicationDelegate>
@property NSStatusItem *statusItem;
@property PreferencesLink *preferencesLink;
@property NSTask *preferencesTask;
@property PreferencesMessageType pendingWindow;
@property BOOL waitingForPreferencesEdit;
@property BOOL authorizing;
@property NSURL *journal;
@property NSMutableDictionary *snapshot;
@property CFMachPortRef inputTap;
@property CFRunLoopSourceRef inputSource;
@property uint64_t restoreAfter;
- (void)handleInput:(CGEventType)type event:(CGEventRef)event;
@end

static CGEventRef ObserveInput(__unused CGEventTapProxy proxy, CGEventType type,
                               CGEventRef event, void *context) {
    [(__bridge DimBar *)context handleInput:type event:event];
    return event;
}

@implementation DimBar

- (void)showAlert:(NSString *)title detail:(NSString *)detail {
    [NSApp activate];
    NSAlert *alert = [NSAlert new];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = title;
    alert.informativeText = detail;
    [alert addButtonWithTitle:@"好"];
    [alert runModal];
}

- (void)applicationDidFinishLaunching:(__unused NSNotification *)notification {
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *support = [files URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *directory = [support URLByAppendingPathComponent:@"DimBar" isDirectory:YES];
    if (![files createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:NULL]) {
        [self showAlert:@"无法启动 DimBar" detail:@"无法创建保存原亮度和电源模式的文件夹。"];
        [NSApp terminate:nil];
        return;
    }
    // Keep an exclusive lock for the lifetime of the process, including launches outside LaunchServices.
    NSURL *lockURL = [directory URLByAppendingPathComponent:@"instance.lock"];
    int lockFile = open(lockURL.fileSystemRepresentation, O_CREAT | O_RDWR | O_CLOEXEC, 0600);
    if (lockFile < 0 || flock(lockFile, LOCK_EX | LOCK_NB) < 0) {
        if (lockFile >= 0) {
            close(lockFile);
        }
        [NSApp terminate:nil];
        return;
    }
    self.journal = [directory URLByAppendingPathComponent:@"Restore.plist"];

    self.statusItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    NSStatusBarButton *button = self.statusItem.button;
    button.target = self;
    button.action = @selector(statusClick:);
    [button sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];

    if ([files fileExistsAtPath:self.journal.path]) {
        self.snapshot = [[NSDictionary dictionaryWithContentsOfURL:self.journal error:NULL] mutableCopy];
    }
    if (self.snapshot) {
        [self watchSessionChanges];
        if (![self restore]) {
            [self showRecoveryAlert];
        }
    } else {
        [self updateControls];
    }
}

- (void)watchSessionChanges {
    NSNotificationCenter *workspace = NSWorkspace.sharedWorkspace.notificationCenter;
    [workspace addObserver:self selector:@selector(restoreForSessionChange:)
                      name:NSWorkspaceWillSleepNotification object:nil];
    [workspace addObserver:self selector:@selector(restoreForSessionChange:)
                      name:NSWorkspaceDidWakeNotification object:nil];
    [workspace addObserver:self selector:@selector(restoreForSessionChange:)
                      name:NSWorkspaceSessionDidResignActiveNotification object:nil];
}

- (NSString *)toggleTitle {
    if (self.snapshot) {
        return @"恢复原亮度和电源模式";
    }
    NSInteger targetBrightness = TargetBrightness();
    return targetBrightness == 0 ? @"将亮度调至最低" :
        [NSString localizedStringWithFormat:@"将亮度设为 %.1f%%", targetBrightness / 10.0];
}

- (void)updateControls {
    BOOL pending = self.snapshot != nil;
    NSString *description = [self toggleTitle];
    NSStatusBarButton *button = self.statusItem.button;
    button.image = [NSImage imageWithSystemSymbolName:pending ? @"sun.min.fill" : @"sun.min"
                            accessibilityDescription:description];
    button.image.template = YES;
    button.title = button.image ? @"" : @"☀";
    button.toolTip = [description stringByAppendingString:@"（右键打开菜单）"];
    [self sendPowerState];
}

- (void)statusClick:(NSStatusBarButton *)button {
    NSEvent *event = NSApp.currentEvent;
    if (event.type == NSEventTypeRightMouseUp || (event.modifierFlags & NSEventModifierFlagControl)) {
        NSMenu *menu = [[NSMenu alloc] initWithTitle:@"DimBar"];
        [menu addItemWithTitle:[self toggleTitle] action:@selector(toggle:) keyEquivalent:@""].target = self;
        [menu addItem:NSMenuItem.separatorItem];
        [menu addItemWithTitle:@"设置…" action:@selector(showPreferences:) keyEquivalent:@","].target = self;
        [menu addItemWithTitle:@"关于" action:@selector(showAbout:) keyEquivalent:@""].target = self;
        [menu addItemWithTitle:@"退出 DimBar" action:@selector(terminate:) keyEquivalent:@"q"].target = NSApp;
        [NSMenu popUpContextMenu:menu withEvent:event forView:button];
        return;
    }
    [self toggle:button];
}

- (void)showInputPermission {
    if (CGRequestListenEventAccess()) {
        return;
    }
    [NSApp activate];
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"允许输入监控后即可使用 DimBar";
    alert.informativeText = @"请在「系统设置 → 隐私与安全性 → 输入监控」中允许 DimBar，然后重新打开应用。DimBar 仅在屏幕变暗期间感知键鼠活动，不读取按键内容。";
    [alert addButtonWithTitle:@"打开系统设置"];
    [alert addButtonWithTitle:@"稍后"];
    if ([alert runModal] == NSAlertFirstButtonReturn) {
        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:
            @"x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"]];
    }
}

- (BOOL)startInputTap {
    CGEventMask events = CGEventMaskBit(kCGEventKeyDown) | CGEventMaskBit(kCGEventKeyUp)
        | CGEventMaskBit(kCGEventFlagsChanged) | CGEventMaskBit(kCGEventMouseMoved)
        | CGEventMaskBit(kCGEventLeftMouseDown) | CGEventMaskBit(kCGEventLeftMouseUp)
        | CGEventMaskBit(kCGEventRightMouseDown) | CGEventMaskBit(kCGEventRightMouseUp)
        | CGEventMaskBit(kCGEventOtherMouseDown) | CGEventMaskBit(kCGEventOtherMouseUp)
        | CGEventMaskBit(kCGEventLeftMouseDragged) | CGEventMaskBit(kCGEventRightMouseDragged)
        | CGEventMaskBit(kCGEventOtherMouseDragged) | CGEventMaskBit(kCGEventScrollWheel);
    self.inputTap = CGEventTapCreate(kCGSessionEventTap, kCGTailAppendEventTap, kCGEventTapOptionListenOnly,
                                    events, ObserveInput, (__bridge void *)self);
    if (self.inputTap) {
        self.inputSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, self.inputTap, 0);
    }
    if (!self.inputSource) {
        [self stopInputTap];
        return NO;
    }
    self.restoreAfter = UINT64_MAX;
    CFRunLoopAddSource(CFRunLoopGetMain(), self.inputSource, kCFRunLoopCommonModes);
    return YES;
}

- (void)stopInputTap {
    if (self.inputSource) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), self.inputSource, kCFRunLoopCommonModes);
        CFRelease(self.inputSource);
        self.inputSource = NULL;
    }
    if (self.inputTap) {
        CFMachPortInvalidate(self.inputTap);
        CFRelease(self.inputTap);
        self.inputTap = NULL;
    }
}

- (void)handleInput:(CGEventType)type event:(CGEventRef)event {
    if (!self.snapshot || self.restoreAfter == UINT64_MAX) {
        return;
    }
    if (type != kCGEventTapDisabledByTimeout && type != kCGEventTapDisabledByUserInput &&
        (!event || CGEventGetTimestamp(event) < self.restoreAfter)) {
        return;
    }
    self.restoreAfter = UINT64_MAX;
    NSDictionary *session = self.snapshot;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.snapshot == session && ![self restore]) {
            [self showRecoveryAlert];
        }
    });
}

- (void)toggle:(__unused id)sender {
    if (!self.snapshot && !self.authorizing && self.preferencesLink) {
        if (self.waitingForPreferencesEdit || [self.preferencesLink send:PreferencesCommitEditing value:0]) {
            self.waitingForPreferencesEdit = YES;
            return;
        }
    }
    [self toggleDisplay];
}

- (void)toggleDisplay {
    if (self.snapshot) {
        if (![self restore]) {
            [self showRecoveryAlert];
        }
        return;
    }
    if (self.authorizing) {
        return;
    }
    if (!CGPreflightListenEventAccess()) {
        [self showInputPermission];
        return;
    }
    CGDirectDisplayID display = BuiltInDisplay();
    NSString *identifier = DisplayIdentifier(display);
    float brightness;
    if (!identifier || !ReadBrightness(display, &brightness)) {
        [self showAlert:@"无法读取内置屏幕亮度" detail:@"请确认内置屏幕已开启。"];
        return;
    }
    NSMutableDictionary *modesToRestore = [NSMutableDictionary dictionary];
    if ([NSUserDefaults.standardUserDefaults boolForKey:useLowPowerKey]) {
        NSDictionary *modes = ReadPowerModes();
        if (!modes) {
            [self showAlert:@"无法读取低电量模式" detail:@"请在 DimBar 设置中关闭低电量模式联动后再试。"];
            return;
        }
        for (NSString *source in modes) {
            if (![modes[source][@"mode"] isEqual:@1]) {
                modesToRestore[source] = modes[source];
            }
        }
    }
    if (![self startInputTap]) {
        [self showAlert:@"无法监听键盘和鼠标" detail:@"请检查 DimBar 的输入监控权限，然后重新打开应用。"];
        return;
    }
    self.snapshot = [@{displayKey: identifier, brightnessKey: @(brightness),
                       powerKey: modesToRestore} mutableCopy];
    if (![self.snapshot writeToURL:self.journal error:NULL]) {
        self.snapshot = nil;
        [self stopInputTap];
        [self showAlert:@"无法保存原亮度和电源模式" detail:@"请确认应用支持文件夹可写，然后再试。"];
        return;
    }
    [self watchSessionChanges];

    for (NSString *source in modesToRestore) {
        if (!SetPowerMode(source, modesToRestore[source][@"setting"], @1)) {
            BOOL restored = [self restore];
            [self showAlert:@"无法开启低电量模式" detail:restored
                ? @"请在 DimBar 设置中撤销并重新授予低电量模式权限，或关闭联动。"
                : @"原状态尚未完全恢复。请检查电源模式授权，然后在菜单中重试恢复。"];
            return;
        }
    }
    if (!SetBrightness(display, (float)TargetBrightness() / 1000.0f)) {
        if ([self restore]) {
            [self showAlert:@"无法设置屏幕亮度" detail:@"请确认内置屏幕已开启，然后重试。"];
        } else {
            [self showRecoveryAlert];
        }
        return;
    }
    self.restoreAfter = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + wakeDelay;
    [self updateControls];
}

- (BOOL)restore {
    [self stopInputTap];
    if (!self.snapshot) {
        return YES;
    }
    NSMutableDictionary *remainingModes = [self.snapshot[powerKey] mutableCopy];
    if (remainingModes.count) {
        NSDictionary *modes = ReadPowerModes();
        for (NSString *source in [remainingModes allKeys]) {
            NSDictionary *savedMode = remainingModes[source];
            if ([savedMode isEqual:modes[source]] ||
                SetPowerMode(source, savedMode[@"setting"], savedMode[@"mode"])) {
                [remainingModes removeObjectForKey:source];
            }
        }
    }
    if (!remainingModes.count) {
        [self.snapshot removeObjectForKey:powerKey];
    } else {
        self.snapshot[powerKey] = remainingModes;
    }
    NSNumber *brightness = self.snapshot[brightnessKey];
    if (brightness && SetBrightness(BuiltInDisplayWithIdentifier(self.snapshot[displayKey]), brightness.floatValue)) {
        [self.snapshot removeObjectForKey:brightnessKey];
        [self.snapshot removeObjectForKey:displayKey];
    }

    BOOL restored = NO;
    if (!self.snapshot.count) {
        NSFileManager *files = NSFileManager.defaultManager;
        restored = [files removeItemAtURL:self.journal error:NULL] ||
            ![files fileExistsAtPath:self.journal.path];
        if (restored) {
            [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
            self.snapshot = nil;
        }
    } else {
        [self.snapshot writeToURL:self.journal error:NULL];
    }
    [self updateControls];
    return restored;
}

- (void)restoreForSessionChange:(__unused NSNotification *)notification {
    if (self.snapshot) {
        [self restore];
    }
}

- (void)showRecoveryAlert {
    [self showAlert:@"原状态尚未完全恢复"
             detail:@"DimBar 已保留恢复记录。请确认内置屏幕已开启，并在菜单中选择「恢复原亮度和电源模式」。"];
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(__unused NSApplication *)sender {
    if ([self restore]) {
        return NSTerminateNow;
    }
    [self showRecoveryAlert];
    return NSTerminateCancel;
}

- (void)sendPowerState {
    if (!self.preferencesLink) {
        return;
    }
    PreferencesPowerStateFlags flags = 0;
    if ([NSUserDefaults.standardUserDefaults boolForKey:useLowPowerKey]) {
        flags |= PreferencesPowerEnabled;
    }
    if (PowerAuthorizationInstalled()) {
        flags |= PreferencesPowerAuthorized;
    }
    if (self.authorizing || self.snapshot) {
        flags |= PreferencesPowerLocked;
    }
    [self.preferencesLink send:PreferencesPowerState value:flags];
}

- (void)preferencesDidEnd {
    if (self.preferencesLink || self.preferencesTask) {
        return;
    }
    PreferencesMessageType pendingWindow = self.pendingWindow;
    if (pendingWindow != PreferencesNoMessage) {
        self.pendingWindow = PreferencesNoMessage;
        [self showWindow:pendingWindow];
    } else {
        malloc_zone_pressure_relief(NULL, 0);
    }
}

- (void)showPreferences:(__unused id)sender {
    [self showWindow:PreferencesShow];
}

- (void)showAbout:(__unused id)sender {
    [self showWindow:PreferencesShowAbout];
}

- (void)showWindow:(PreferencesMessageType)window {
    if ([self.preferencesLink send:window value:0]) {
        return;
    }
    if (self.preferencesTask) {
        self.pendingWindow = window;
        return;
    }
    if (![self launchPreferences:window]) {
        [self showAlert:@"无法打开 DimBar 窗口" detail:@"请重试，或退出并重新打开 DimBar。"];
    }
}

- (BOOL)launchPreferences:(PreferencesMessageType)window {
    int sockets[2];
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, sockets) != 0) {
        return NO;
    }
    if (fcntl(sockets[1], F_SETFD, FD_CLOEXEC) < 0) {
        close(sockets[0]);
        close(sockets[1]);
        return NO;
    }
    __weak DimBar *owner = self;
    PreferencesLink *link = [[PreferencesLink alloc] initWithSocket:sockets[0]
        receive:^(PreferencesMessageType type, int32_t value) { [owner receivePreference:type value:value]; }
        closed:^{
            owner.preferencesLink = nil;
            if (owner.waitingForPreferencesEdit) {
                owner.waitingForPreferencesEdit = NO;
                [owner toggleDisplay];
            }
            [owner preferencesDidEnd];
        }];
    NSFileHandle *input = [[NSFileHandle alloc] initWithFileDescriptor:sockets[1] closeOnDealloc:YES];
    if (!link) {
        return NO;
    }

    NSTask *task = [NSTask new];
    task.executableURL = NSBundle.mainBundle.executableURL;
    task.arguments = @[@"--preferences"];
    task.standardInput = input;
    task.terminationHandler = ^(__unused NSTask *finished) {
        dispatch_async(dispatch_get_main_queue(), ^{
            owner.preferencesTask = nil;
            [owner preferencesDidEnd];
        });
    };
    if (![task launchAndReturnError:NULL]) {
        return NO;
    }
    [input closeFile];
    self.preferencesTask = task;
    self.preferencesLink = link;
    [link send:PreferencesBrightness value:(int32_t)TargetBrightness()];
    [self sendPowerState];
    return [link send:window value:0];
}

- (void)receivePreference:(PreferencesMessageType)type value:(int32_t)value {
    if (type == PreferencesEditingCommitted) {
        if (self.waitingForPreferencesEdit) {
            self.waitingForPreferencesEdit = NO;
            if (value) {
                [self toggleDisplay];
            }
        }
        return;
    }
    if (type == PreferencesBrightness) {
        if (value >= 0 && value <= 1000) {
            [NSUserDefaults.standardUserDefaults setInteger:value forKey:targetBrightnessKey];
            [self updateControls];
        }
        return;
    }
    if (self.authorizing || self.snapshot) {
        [self sendPowerState];
        return;
    }
    if (type == PreferencesRevokePower) {
        [self requestPowerAuthorization:NO];
    } else if (type == PreferencesSetPower) {
        [self changePowerPreference:value != 0];
    }
}

- (void)changePowerPreference:(BOOL)enabled {
    if (!enabled) {
        [NSUserDefaults.standardUserDefaults setBool:NO forKey:useLowPowerKey];
    } else if (!ReadPowerModes()) {
        [self.preferencesLink send:PreferencesPowerError value:PreferencesPowerUnavailable];
    } else if (!PowerAuthorizationInstalled()) {
        [self requestPowerAuthorization:YES];
        return;
    } else {
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:useLowPowerKey];
    }
    [self sendPowerState];
}

- (void)requestPowerAuthorization:(BOOL)install {
    self.authorizing = YES;
    [self sendPowerState];
    ChangePowerAuthorization(install, ^(BOOL success) {
        self.authorizing = NO;
        if (success) {
            [NSUserDefaults.standardUserDefaults setBool:install forKey:useLowPowerKey];
        } else {
            [self.preferencesLink send:PreferencesPowerError value:install
                ? PreferencesPowerInstallFailed : PreferencesPowerRevokeFailed];
        }
        [self sendPowerState];
    });
}

@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc == 2 && strcmp(argv[1], "--preferences") == 0) {
            RunPreferences();
            return 0;
        }
        NSApplication *application = NSApplication.sharedApplication;
        __attribute__((objc_precise_lifetime)) DimBar *delegate = [DimBar new];
        application.delegate = delegate;
        [application run];
    }
    return 0;
}
