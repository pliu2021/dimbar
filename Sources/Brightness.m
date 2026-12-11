#import "Brightness.h"
#import <ColorSync/ColorSync.h>
#import <dlfcn.h>
#import <math.h>

static int (*getBrightness)(CGDirectDisplayID, float *);
static int (*setBrightness)(CGDirectDisplayID, float);

static void LoadBrightnessFunctions(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *services = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
                                RTLD_LAZY | RTLD_LOCAL);
        if (services) {
            getBrightness = dlsym(services, "DisplayServicesGetBrightness");
            setBrightness = dlsym(services, "DisplayServicesSetBrightness");
        }
    });
}

CGDirectDisplayID BuiltInDisplay(void) {
    CGDirectDisplayID displays[32];
    uint32_t count = 0;
    if (CGGetActiveDisplayList(32, displays, &count) == kCGErrorSuccess) {
        for (uint32_t index = 0; index < count; index++) {
            if (CGDisplayIsBuiltin(displays[index])) {
                return displays[index];
            }
        }
    }
    return kCGNullDirectDisplay;
}

NSString *DisplayIdentifier(CGDirectDisplayID display) {
    CFUUIDRef uuid = display ? CGDisplayCreateUUIDFromDisplayID(display) : NULL;
    if (!uuid) {
        return nil;
    }
    NSString *identifier = CFBridgingRelease(CFUUIDCreateString(kCFAllocatorDefault, uuid));
    CFRelease(uuid);
    return identifier;
}

CGDirectDisplayID BuiltInDisplayWithIdentifier(NSString *identifier) {
    if (![identifier isKindOfClass:NSString.class]) {
        return kCGNullDirectDisplay;
    }
    CFUUIDRef uuid = CFUUIDCreateFromString(kCFAllocatorDefault, (__bridge CFStringRef)identifier);
    if (!uuid) {
        return kCGNullDirectDisplay;
    }
    CGDirectDisplayID display = CGDisplayGetDisplayIDFromUUID(uuid);
    CFRelease(uuid);
    return display && CGDisplayIsOnline(display) && CGDisplayIsBuiltin(display)
        ? display : kCGNullDirectDisplay;
}

BOOL ReadBrightness(CGDirectDisplayID display, float *brightness) {
    LoadBrightnessFunctions();
    return display && getBrightness && setBrightness && getBrightness(display, brightness) == 0
        && isfinite(*brightness) && *brightness >= 0.0f && *brightness <= 1.0f;
}

BOOL SetBrightness(CGDirectDisplayID display, float brightness) {
    LoadBrightnessFunctions();
    return display && setBrightness && isfinite(brightness) && brightness >= 0.0f
        && brightness <= 1.0f && setBrightness(display, brightness) == 0;
}
