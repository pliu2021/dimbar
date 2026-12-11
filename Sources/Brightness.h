#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

CGDirectDisplayID BuiltInDisplay(void);
NSString *DisplayIdentifier(CGDirectDisplayID display);
CGDirectDisplayID BuiltInDisplayWithIdentifier(NSString *identifier);
BOOL ReadBrightness(CGDirectDisplayID display, float *brightness);
BOOL SetBrightness(CGDirectDisplayID display, float brightness);
