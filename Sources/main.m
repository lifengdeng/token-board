#import "Interface.h"
#import <signal.h>

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        signal(SIGPIPE, SIG_IGN);
        NSString *mode = argc > 1 ? [NSString stringWithUTF8String:argv[1]] : @"";
        if ([mode hasPrefix:@"chrome-extension://"]) return TBRunBrowserHost(mode);
        if ([mode isEqual:@"--claude-statusline"] && argc == 3)
            return TBRunClaudeStatusLine([NSString stringWithUTF8String:argv[2]]);
        if ([mode isEqual:@"--verify-codex"] && argc == 2) {
            NSString *identifier = NSUUID.UUID.UUIDString;
            NSError *error = nil;
            NSDictionary *record = @{@"id":identifier, @"type":@"personal"};
            NSDictionary *profile = TBReadCodexIdentity(record, &error);
            if (profile || ![error.localizedDescription isEqual:@"请先为这个账号连接 ChatGPT。"]) {
                fprintf(stderr, "%s\n", (error.localizedDescription ?: @"Unexpected Codex identity response").UTF8String);
                return 1;
            }
            error = nil;
            NSDictionary *snapshot = TBReadCodex(record, &error);
            if (snapshot || ![error.localizedDescription isEqual:@"请先为这个账号连接 ChatGPT。"]) {
                fprintf(stderr, "%s\n", (error.localizedDescription ?: @"Unexpected Codex response").UTF8String);
                return 1;
            }
            puts("Codex App Server handshake and signed-out response verified.");
            return 0;
        }
        NSApplication *app = NSApplication.sharedApplication;
        BOOL capture = [mode isEqual:@"--capture-demo"] && argc == 3;
        TBApp *delegate = [[TBApp alloc] initWithDemo:capture || [mode isEqual:@"--demo"]];
        delegate.opensSettingsOnLaunch = [mode isEqual:@"--settings"];
        if (capture) {
            [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
            [app finishLaunching];
            NSString *directory = [NSString stringWithUTF8String:argv[2]];
            return [delegate captureDemoTo:[NSURL fileURLWithPath:directory isDirectory:YES]] ? 0 : 1;
        }
        app.delegate = delegate;
        [app run];
        [delegate description];
        return 0;
    }
}
