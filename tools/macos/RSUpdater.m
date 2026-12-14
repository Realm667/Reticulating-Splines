// Launch only on an explicit player request. Sparkle updates the enclosing game,
// never the helper itself. Godot retains its regular close/save/cloud handlers.
#import <Cocoa/Cocoa.h>
#import <Sparkle/Sparkle.h>

@interface RSUpdater : NSObject <NSApplicationDelegate, SPUUpdaterDelegate>
@property(nonatomic, strong) SPUUpdater *updater;
@property(nonatomic, copy) NSString *feed;
@property(nonatomic, copy) NSString *archive;
@property(nonatomic, copy) NSString *version;
@end

@implementation RSUpdater
- (NSString *)feedURLStringForUpdater:(SPUUpdater *)updater {
    return self.feed;
}

- (BOOL)updater:(SPUUpdater *)updater shouldProceedWithUpdate:(SUAppcastItem *)item
    updateCheck:(SPUUpdateCheck)check error:(NSError *__autoreleasing *)error {
    if ([item.fileURL.absoluteString isEqualToString:self.archive] &&
        [item.displayVersionString isEqualToString:self.version]) {
        return YES;
    }
    if (error) *error = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorBadURL userInfo:nil];
    return NO;
}

- (void)updater:(SPUUpdater *)updater didFinishUpdateCycleForUpdateCheck:(SPUUpdateCheck)check
          error:(NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{ [NSApp terminate:nil]; });
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [NSApp activateIgnoringOtherApps:YES];
    [self.updater checkForUpdates];
}

- (int)runForVersion:(NSString *)version test:(BOOL)test {
    if (!version || version.length > 40 || [version rangeOfString:
        @"^[0-9]+\\.[0-9]+\\.[0-9]+(-(beta|rc)\\.[1-9][0-9]*)?\\z"
        options:NSRegularExpressionSearch].location == NSNotFound) return 2;
    NSURL *url = NSBundle.mainBundle.bundleURL;
    // ReticulatingSplines.app/Contents/Helpers/RSUpdater.app
    for (int i = 0; i < 3; i++) url = url.URLByDeletingLastPathComponent;
    NSBundle *game = [NSBundle bundleWithURL:url];
    if (![game.bundleIdentifier isEqualToString:@"net.realm667.reticulating-splines"] ||
        ![game.infoDictionary[@"SURequireSignedFeed"] boolValue] ||
        ![game.infoDictionary[@"SUVerifyUpdateBeforeExtraction"] boolValue]) return 3;

    NSString *base = [@"https://github.com/Realm667/Reticulating-Splines/releases/download/v"
        stringByAppendingFormat:@"%@/", version];
    self.version = version;
    self.feed = [base stringByAppendingString:@"ReticulatingSplines-macos.xml"];
    self.archive = [base stringByAppendingFormat:@"ReticulatingSplines-%@-macos-universal.dmg", version];

    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    NSApp.delegate = self;
    SPUStandardUserDriver *driver = [[SPUStandardUserDriver alloc] initWithHostBundle:game delegate:nil];
    self.updater = [[SPUUpdater alloc] initWithHostBundle:game applicationBundle:game
                                              userDriver:driver delegate:self];
    NSError *error = nil;
    if (![self.updater startUpdater:&error]) {
        if (!test && error) [NSApp presentError:error];
        return 4;
    }
    // Package smoke exercises framework loading, host lookup and configuration offline.
    if (!test) [NSApp run];
    return 0;
}
@end

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 2) return 2;
        NSString *version = [NSString stringWithUTF8String:argv[1]];
        BOOL test = [version isEqualToString:@"--self-test"];
        return [[RSUpdater new] runForVersion:(test ? @"1.0.0-beta.4" : version) test:test];
    }
}
