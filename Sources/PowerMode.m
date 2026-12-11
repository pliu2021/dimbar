#import "PowerMode.h"
#import <unistd.h>

static NSDictionary<NSString *, NSString *> *PowerSources(void) {
    return @{@"Battery Power:": @"-b", @"AC Power:": @"-c", @"UPS Power:": @"-u"};
}

NSDictionary *ReadPowerModes(void) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/pmset"];
    task.arguments = @[@"-g", @"custom"];
    task.environment = @{@"LC_ALL": @"C"};
    task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    NSPipe *output = [NSPipe pipe];
    task.standardOutput = output;
    if (![task launchAndReturnError:NULL]) {
        return nil;
    }
    NSData *data = [output.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    if (task.terminationStatus != 0) {
        return nil;
    }

    NSString *lines = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    NSCharacterSet *spaces = NSCharacterSet.whitespaceCharacterSet;
    NSDictionary *sources = PowerSources();
    NSMutableDictionary *modes = [NSMutableDictionary dictionary];
    NSString *source = nil;
    for (NSString *line in [lines componentsSeparatedByString:@"\n"]) {
        if ([line hasSuffix:@":"]) {
            source = sources[line];
            continue;
        }
        if (!source) {
            continue;
        }
        NSScanner *scanner = [NSScanner scannerWithString:line];
        NSString *setting = nil;
        if (![scanner scanUpToCharactersFromSet:spaces intoString:&setting]) {
            continue;
        }
        BOOL isPowerMode = [setting isEqualToString:@"powermode"];
        if (!isPowerMode && ![setting isEqualToString:@"lowpowermode"]) {
            continue;
        }
        NSInteger mode;
        if ([scanner scanInteger:&mode] && scanner.isAtEnd &&
            mode >= 0 && mode <= (isPowerMode ? 2 : 1) &&
            (isPowerMode || !modes[source])) {
            modes[source] = @{@"setting": setting, @"mode": @(mode)};
        }
    }
    return modes.count ? modes : nil;
}

BOOL SetPowerMode(NSString *source, NSString *setting, NSNumber *mode) {
    if (![PowerSources().allValues containsObject:source] ||
        ![setting isKindOfClass:NSString.class] || ![mode isKindOfClass:NSNumber.class]) {
        return NO;
    }
    NSInteger value = mode.integerValue;
    BOOL isPowerMode = [setting isEqualToString:@"powermode"];
    if ((!isPowerMode && ![setting isEqualToString:@"lowpowermode"]) ||
        ![mode isEqualToNumber:@(value)] || value < 0 || value > (isPowerMode ? 2 : 1)) {
        return NO;
    }

    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/sudo"];
    task.arguments = @[@"-n", @"-k", @"--", @"/usr/bin/pmset", source, setting, mode.stringValue];
    task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    if (![task launchAndReturnError:NULL]) {
        return NO;
    }
    [task waitUntilExit];
    return task.terminationStatus == 0;
}

static NSString *RulePath(void) {
    return [NSString stringWithFormat:@"/private/etc/sudoers.d/dimbar-%u", getuid()];
}

BOOL PowerAuthorizationInstalled(void) {
    return [NSFileManager.defaultManager fileExistsAtPath:RulePath()];
}

void ChangePowerAuthorization(BOOL install, void (^completion)(BOOL success)) {
    NSString *shellCommand;
    if (install) {
        NSMutableArray *commands = [NSMutableArray array];
        for (NSString *source in @[@"-b", @"-c", @"-u"]) {
            for (NSString *setting in @[@"lowpowermode", @"powermode"]) {
                int highestMode = [setting isEqualToString:@"powermode"] ? 2 : 1;
                for (int mode = 0; mode <= highestMode; mode++) {
                    [commands addObject:[NSString stringWithFormat:@"/usr/bin/pmset %@ %@ %d",
                                         source, setting, mode]];
                }
            }
        }
        // A numeric sudoers user is prefixed by #. The command list uses literal arguments.
        NSString *rule = [NSString stringWithFormat:@"#%u ALL=(root) NOPASSWD: %@",
                          getuid(), [commands componentsJoinedByString:@", "]];
        shellCommand = [NSString stringWithFormat:
            @"set -e\n"
             "rule=$(/usr/bin/mktemp /private/etc/sudoers.d/.dimbar.XXXXXX)\n"
             "trap '/bin/rm -f \"$rule\"' EXIT\n"
             "/usr/bin/printf '%%s\\n' '%@' > \"$rule\"\n"
             "/usr/sbin/chown root:wheel \"$rule\"\n"
             "/bin/chmod 0440 \"$rule\"\n"
             "/usr/sbin/visudo -c -q -f \"$rule\"\n"
             "/bin/mv -f \"$rule\" '%@'", rule, RulePath()];
    } else {
        shellCommand = [NSString stringWithFormat:@"/bin/rm -f '%@'", RulePath()];
    }

    // Pass the shell command as an argument so it does not need AppleScript escaping.
    NSString *script = @"on run argv\n"
                         "do shell script (item 1 of argv) with administrator privileges\n"
                         "end run";
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/osascript"];
    task.arguments = @[@"-e", script, shellCommand];
    task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    task.terminationHandler = ^(NSTask *finished) {
        BOOL success = finished.terminationStatus == 0 && PowerAuthorizationInstalled() == install;
        dispatch_async(dispatch_get_main_queue(), ^{ completion(success); });
    };
    if (![task launchAndReturnError:NULL]) {
        completion(NO);
    }
}
