#import <AppKit/AppKit.h>
#import <ServiceManagement/ServiceManagement.h>
#include <math.h>
#include <unistd.h>

#import "PreferencesLink.h"

static NSString *const projectURL = @"https://github.com/pliu2021/dimbar";

@interface PreferencesWindow : NSObject <NSApplicationDelegate, NSWindowDelegate>
@property PreferencesLink *link;
@property NSWindow *preferences;
@property NSWindow *about;
@property NSButton *startAtLoginCheckbox;
@property NSButton *loginApprovalButton;
@property NSSlider *brightnessSlider;
@property NSTextField *brightnessField;
@property NSStepper *brightnessStepper;
@property NSButton *powerCheckbox;
@property NSButton *revokeButton;
@property int32_t targetBrightness;
@property PreferencesPowerStateFlags powerState;
@end

@implementation PreferencesWindow

- (void)showAlert:(NSString *)title detail:(NSString *)detail {
    if (!self.preferences) {
        return;
    }
    NSAlert *alert = [NSAlert new];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = title;
    alert.informativeText = detail;
    [alert addButtonWithTitle:@"好"];
    [alert beginSheetModalForWindow:self.preferences completionHandler:nil];
}

- (void)updatePowerControls {
    BOOL enabled = (self.powerState & PreferencesPowerEnabled) != 0;
    BOOL locked = (self.powerState & PreferencesPowerLocked) != 0;
    self.powerCheckbox.state = enabled ? NSControlStateValueOn : NSControlStateValueOff;
    self.powerCheckbox.enabled = !locked;
    self.revokeButton.hidden = (self.powerState & PreferencesPowerAuthorized) == 0;
    self.revokeButton.enabled = !locked;
}

- (void)showPreferences {
    if (!self.preferences) {
        self.preferences = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 420, 192)
             styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
             backing:NSBackingStoreBuffered defer:NO];
        self.preferences.title = @"DimBar 设置";
        self.preferences.releasedWhenClosed = NO;
        self.preferences.delegate = self;
        self.preferences.autorecalculatesKeyViewLoop = YES;
        [self.preferences center];

        self.startAtLoginCheckbox = [NSButton checkboxWithTitle:@"登录时启动 DimBar"
                                                target:self action:@selector(changeStartAtLogin:)];
        self.loginApprovalButton = [NSButton buttonWithTitle:@"在系统设置中批准…"
                                              target:self action:@selector(openLoginItemSettings:)];
        NSStackView *loginRow = [NSStackView stackViewWithViews:@[self.startAtLoginCheckbox,
                                                                self.loginApprovalButton]];
        loginRow.alignment = NSLayoutAttributeCenterY;

        CGFloat percent = self.targetBrightness / 10.0;
        self.brightnessSlider = [NSSlider sliderWithValue:percent minValue:0 maxValue:100
                                                    target:self action:@selector(changeTargetBrightness:)];
        self.brightnessSlider.continuous = NO;
        self.brightnessSlider.accessibilityLabel = @"目标亮度";
        [self.brightnessSlider setContentHuggingPriority:NSLayoutPriorityDefaultLow
                                         forOrientation:NSLayoutConstraintOrientationHorizontal];

        NSNumberFormatter *formatter = [NSNumberFormatter new];
        formatter.numberStyle = NSNumberFormatterDecimalStyle;
        formatter.minimum = @0;
        formatter.maximum = @100;
        formatter.minimumFractionDigits = 1;
        formatter.maximumFractionDigits = 1;
        self.brightnessField = [NSTextField textFieldWithString:@""];
        self.brightnessField.formatter = formatter;
        self.brightnessField.objectValue = @(percent);
        self.brightnessField.alignment = NSTextAlignmentRight;
        self.brightnessField.font = [NSFont monospacedDigitSystemFontOfSize:NSFont.systemFontSize
                                                                     weight:NSFontWeightRegular];
        self.brightnessField.accessibilityLabel = @"目标亮度百分比";
        self.brightnessField.target = self;
        self.brightnessField.action = @selector(changeTargetBrightness:);
        self.brightnessField.cell.sendsActionOnEndEditing = YES;

        self.brightnessStepper = [NSStepper new];
        self.brightnessStepper.minValue = 0;
        self.brightnessStepper.maxValue = 100;
        self.brightnessStepper.increment = 0.1;
        self.brightnessStepper.valueWraps = NO;
        self.brightnessStepper.doubleValue = percent;
        self.brightnessStepper.target = self;
        self.brightnessStepper.action = @selector(changeTargetBrightness:);
        self.brightnessStepper.accessibilityLabel = @"微调目标亮度";

        NSStackView *brightnessRow = [NSStackView stackViewWithViews:@[
            [NSTextField labelWithString:@"目标亮度"], self.brightnessSlider, self.brightnessField,
            [NSTextField labelWithString:@"%"], self.brightnessStepper
        ]];
        brightnessRow.alignment = NSLayoutAttributeCenterY;

        self.powerCheckbox = [NSButton checkboxWithTitle:@"同时开启系统低电量模式"
                                           target:self action:@selector(changePowerPreference:)];
        NSTextField *hint = [NSTextField wrappingLabelWithString:
            @"应用目标亮度 3 秒后，首次使用键鼠时恢复原状态。低电量模式联动需要管理员授权。"];
        hint.textColor = NSColor.secondaryLabelColor;
        hint.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
        self.revokeButton = [NSButton buttonWithTitle:@"撤销低电量模式授权…"
                                             target:self action:@selector(revokePowerAuthorization:)];
        self.revokeButton.bezelStyle = NSBezelStyleRounded;

        NSStackView *stack = [NSStackView stackViewWithViews:@[loginRow, brightnessRow, self.powerCheckbox,
                                                             hint, self.revokeButton]];
        stack.orientation = NSUserInterfaceLayoutOrientationVertical;
        stack.alignment = NSLayoutAttributeLeading;
        stack.spacing = 12;
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        NSView *content = self.preferences.contentView;
        [content addSubview:stack];
        [NSLayoutConstraint activateConstraints:@[
            [stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:20],
            [stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
            [stack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-20],
            [brightnessRow.widthAnchor constraintEqualToAnchor:stack.widthAnchor],
            [self.brightnessField.widthAnchor constraintEqualToConstant:62],
            [hint.widthAnchor constraintEqualToAnchor:stack.widthAnchor]
        ]];
    }
    [self updatePowerControls];
    [self refreshLoginItemControls];
    [NSApp activate];
    [self.preferences makeKeyAndOrderFront:nil];
}

- (void)showAbout {
    if (!self.about) {
        self.about = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 310, 156)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskFullSizeContentView
            backing:NSBackingStoreBuffered defer:NO];
        self.about.title = @"关于 DimBar";
        self.about.titleVisibility = NSWindowTitleHidden;
        self.about.titlebarAppearsTransparent = YES;
        self.about.movableByWindowBackground = YES;
        self.about.releasedWhenClosed = NO;
        self.about.delegate = self;
        [self.about center];

        NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"未知";
        NSMutableParagraphStyle *centered = [NSMutableParagraphStyle new];
        centered.alignment = NSTextAlignmentCenter;
        centered.lineSpacing = 3;
        NSFont *detailFont = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
        NSString *title = [NSString stringWithFormat:@"DimBar\n版本 %@", version];
        NSMutableAttributedString *headingText = [[NSMutableAttributedString alloc] initWithString:title attributes:@{
            NSFontAttributeName: detailFont,
            NSForegroundColorAttributeName: NSColor.secondaryLabelColor,
            NSParagraphStyleAttributeName: centered
        }];
        [headingText addAttributes:@{
            NSFontAttributeName: [NSFont systemFontOfSize:28 weight:NSFontWeightSemibold],
            NSForegroundColorAttributeName: NSColor.labelColor
        } range:[title rangeOfString:@"DimBar"]];
        NSTextField *heading = [NSTextField labelWithAttributedString:headingText];
        heading.maximumNumberOfLines = 2;

        NSTextField *authorLabel = [NSTextField labelWithString:@"作者 Pengfei"];
        authorLabel.textColor = NSColor.secondaryLabelColor;
        NSButton *repoLink = [NSButton buttonWithTitle:projectURL target:self action:@selector(openProject:)];
        repoLink.bordered = NO;
        repoLink.attributedTitle = [[NSAttributedString alloc] initWithString:projectURL attributes:@{
            NSFontAttributeName: detailFont,
            NSForegroundColorAttributeName: NSColor.linkColor,
            NSUnderlineStyleAttributeName: @(NSUnderlineStyleSingle)
        }];
        repoLink.toolTip = @"在浏览器中打开 GitHub 项目";

        NSView *content = self.about.contentView;
        for (NSView *view in @[heading, authorLabel, repoLink]) {
            view.translatesAutoresizingMaskIntoConstraints = NO;
            [content addSubview:view];
        }
        [NSLayoutConstraint activateConstraints:@[
            [heading.topAnchor constraintEqualToAnchor:content.topAnchor constant:28],
            [heading.centerXAnchor constraintEqualToAnchor:content.centerXAnchor],
            [authorLabel.topAnchor constraintEqualToAnchor:heading.bottomAnchor constant:13],
            [authorLabel.centerXAnchor constraintEqualToAnchor:content.centerXAnchor],
            [repoLink.topAnchor constraintEqualToAnchor:authorLabel.bottomAnchor constant:12],
            [repoLink.centerXAnchor constraintEqualToAnchor:content.centerXAnchor]
        ]];
    }
    [NSApp activate];
    [self.about makeKeyAndOrderFront:nil];
}

- (void)openProject:(__unused id)sender {
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:projectURL]];
}

- (void)changeTargetBrightness:(NSControl *)sender {
    double percent = sender == self.brightnessField && !sender.objectValue ? NAN : sender.doubleValue;
    if (!isfinite(percent)) {
        percent = self.targetBrightness / 10.0;
    }
    NSInteger tenths = lround(MIN(100.0, MAX(0.0, percent)) * 10.0);
    self.targetBrightness = (int32_t)tenths;
    self.brightnessSlider.doubleValue = tenths / 10.0;
    self.brightnessField.objectValue = @(tenths / 10.0);
    self.brightnessStepper.doubleValue = tenths / 10.0;
    [self.link send:PreferencesBrightness value:self.targetBrightness];
}

- (void)refreshLoginItemControls {
    SMAppServiceStatus status = SMAppService.mainAppService.status;
    BOOL requiresApproval = status == SMAppServiceStatusRequiresApproval;
    self.startAtLoginCheckbox.state = status == SMAppServiceStatusEnabled || requiresApproval
        ? NSControlStateValueOn : NSControlStateValueOff;
    self.loginApprovalButton.hidden = !requiresApproval;
}

- (void)windowDidBecomeKey:(NSNotification *)notification {
    if (notification.object == self.preferences) {
        [self refreshLoginItemControls];
    }
}

- (void)windowWillClose:(NSNotification *)notification {
    if (notification.object == self.about) {
        self.about.delegate = nil;
        self.about = nil;
    } else if (notification.object == self.preferences) {
        if (self.brightnessField.currentEditor && ![self.preferences makeFirstResponder:nil]) {
            [self.brightnessField abortEditing];
        }
        self.preferences.delegate = nil;
        self.preferences = nil;
        self.startAtLoginCheckbox = nil;
        self.loginApprovalButton = nil;
        self.brightnessSlider = nil;
        self.brightnessField = nil;
        self.brightnessStepper = nil;
        self.powerCheckbox = nil;
        self.revokeButton = nil;
    }
    if (!self.about && !self.preferences) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self.about && !self.preferences) {
                [NSApp terminate:nil];
            }
        });
    }
}

- (void)changeStartAtLogin:(NSButton *)sender {
    SMAppService *service = SMAppService.mainAppService;
    BOOL enable = sender.state == NSControlStateValueOn;
    NSError *error = nil;
    BOOL success = enable ? [service registerAndReturnError:&error] : [service unregisterAndReturnError:&error];
    [self refreshLoginItemControls];
    if (!success && sender.state != (enable ? NSControlStateValueOn : NSControlStateValueOff)) {
        [self showAlert:enable ? @"无法开启登录时启动" : @"无法关闭登录时启动"
                 detail:error.localizedDescription ?: @"请在 macOS 的「登录项」设置中检查 DimBar。"];
    }
}

- (void)openLoginItemSettings:(__unused id)sender {
    [SMAppService openSystemSettingsLoginItems];
}

- (void)changePowerPreference:(NSButton *)sender {
    [self.link send:PreferencesSetPower value:sender.state == NSControlStateValueOn];
}

- (void)revokePowerAuthorization:(__unused id)sender {
    [self.link send:PreferencesRevokePower value:0];
}

- (void)receive:(PreferencesMessageType)type value:(int32_t)value {
    switch (type) {
        case PreferencesShow:
            [self showPreferences];
            break;
        case PreferencesShowAbout:
            [self showAbout];
            break;
        case PreferencesBrightness:
            self.targetBrightness = value;
            break;
        case PreferencesPowerState:
            self.powerState = value;
            [self updatePowerControls];
            break;
        case PreferencesPowerError:
            if (value == PreferencesPowerUnavailable) {
                [self showAlert:@"当前系统没有可用的低电量模式设置"
                         detail:@"可以继续使用屏幕亮度功能。"];
            } else {
                [self showAlert:value == PreferencesPowerInstallFailed
                    ? @"低电量模式未获得授权" : @"低电量模式授权未撤销"
                         detail:@"可在 DimBar 设置中重试。"];
            }
            break;
        case PreferencesCommitEditing: {
            BOOL committed = !self.brightnessField.currentEditor || [self.preferences makeFirstResponder:nil];
            [self.link send:PreferencesEditingCommitted value:committed];
            break;
        }
        default:
            break;
    }
}

@end

void RunPreferences(void) {
    __attribute__((objc_precise_lifetime)) PreferencesWindow *window = [PreferencesWindow new];
    __weak PreferencesWindow *weakWindow = window;
    window.link = [[PreferencesLink alloc] initWithSocket:STDIN_FILENO
        receive:^(PreferencesMessageType type, int32_t value) { [weakWindow receive:type value:value]; }
        closed:^{ [NSApp terminate:nil]; }];
    if (!window.link) {
        return;
    }
    NSApplication *application = NSApplication.sharedApplication;
    application.delegate = window;
    [application run];
}
