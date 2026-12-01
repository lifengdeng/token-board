#import <AppKit/AppKit.h>
#import "Sources.h"

@interface TBApp : NSObject <NSApplicationDelegate, NSWindowDelegate>
@property BOOL opensSettingsOnLaunch;
- (instancetype)initWithDemo:(BOOL)demo;
- (BOOL)captureDemoTo:(NSURL *)directory;
@end
