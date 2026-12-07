/*
 * Capability probe application (NOT part of VLC for iOS).
 *
 * Purpose: establish, on the pinned xtool + Xcode 27.2 slim SDK toolchain, whether a
 * prebuilt dynamic .xcframework of VLC's real multimedia engine (VLCKit 4.0.0-a27) can be
 * declared in an external xtool.yml v2 manifest, imported from Objective-C, linked, and
 * assembled into an installable simulator .app. This isolates the toolchain capability from
 * the application's own (likely unsupported) Xcode/CocoaPods build system.
 *
 * The probe is read-only with respect to vlc-ios: it contains no application source.
 */

#import <UIKit/UIKit.h>
#import <VLCKit/VLCKit.h>

// Implemented in Probe.swift and exported with @objc(ProbeSwiftDescription).
extern NSString *ProbeSwiftDescription(void);

@interface ProbeAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation ProbeAppDelegate

- (BOOL)application:(UIApplication *)application
    didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];

    UIViewController *controller = [UIViewController new];
    controller.view.backgroundColor = [UIColor systemBackgroundColor];

    UILabel *label = [[UILabel alloc] initWithFrame:CGRectInset(controller.view.bounds, 16, 16)];
    label.numberOfLines = 0;
    label.textAlignment = NSTextAlignmentCenter;
    label.accessibilityIdentifier = @"probeStatus";

    // Touch three independent VLCKit symbol families so the linker cannot satisfy the
    // reference from a stub: a class, a class factory, and an instance property.
    NSString *playerClass = NSStringFromClass([VLCMediaPlayer class]);
    VLCMedia *media = [VLCMedia mediaWithPath:@"/nonexistent.mp4"];
    NSString *mediaDescription = [media description] ?: @"nil";

    label.text = [NSString stringWithFormat:
        @"xtool + VLCKit probe\n%@\n%@\n%@",
        playerClass, mediaDescription, ProbeSwiftDescription()];
    [controller.view addSubview:label];

    self.window.rootViewController = controller;
    [self.window makeKeyAndVisible];

    NSLog(@"[probe] VLCKit linked; player=%@ media=%@", playerClass, mediaDescription);
    return YES;
}

@end

int main(int argc, char *argv[])
{
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([ProbeAppDelegate class]));
    }
}
