//
// Bridging header for the capability probe. VLC for iOS relies on a bridging header
// (Sources/Headers/VLC-iOS-Bridging-Header.h) plus a prefix header; this probe checks that
// xtool's `host.bridgingHeader` path works at all before any claim is made about the app's.
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
