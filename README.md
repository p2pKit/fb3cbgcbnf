# Independent 14-Application Compatibility Qualification Campaign

Independent, read-only qualification of the Linux-based Apple build (`xtool`) and iOS Simulator (`x86sim` + `metal2vulkan` + `ui-test-actions`) platform across 14 real-world applications on standard free GitHub-hosted Ubuntu runners.

See [`BASELINE.md`](./BASELINE.md) for the exact pinned toolchain/simulator revisions, runner provisioning, read-only policy, branch isolation rules, and issue-filing rubric.

## Assigned Applications

| Agent | Directory | Application | Repository | Scope |
|---|---|---|---|---|
| 01 | `apps/01-kira-manga/` | Kira Manga | `kira-manga/kira-app` | Full iOS build & runtime qualification |
| 02 | `apps/02-mobile-release-kit/` | Mobile Release Kit | `Apdelrahman1911/mobile-release-kit` | **macOS build & automated tests on Ubuntu only** |
| 03 | `apps/03-twafiq/` | Twafiq | `Apdelrahman1911/twafiq` (private) | Full iOS build & runtime qualification (strictly sanitized) |
| 04 | `apps/04-sleet/` | Sleet | `Apdelrahman1911/sleet` (private) | Full iOS build & runtime qualification (strictly sanitized) |
| 05 | `apps/05-ice-cubes/` | Ice Cubes | `Dimillian/IceCubesApp` | Full iOS build & runtime qualification |
| 06 | `apps/06-netnewswire/` | NetNewsWire | `Ranchero-Software/NetNewsWire` | Full iOS build & runtime qualification |
| 07 | `apps/07-people-in-space/` | PeopleInSpace | `joreilly/PeopleInSpace` | KMP / Compose Multiplatform / SwiftUI iOS clients |
| 08 | `apps/08-firefox-ios/` | Firefox for iOS | `mozilla-mobile/firefox-ios` | Full iOS build & runtime qualification |
| 09 | `apps/09-vlc-ios/` | VLC for iOS | `videolan/vlc-ios` | Full iOS build & runtime qualification |
| 10 | `apps/10-organic-maps/` | Organic Maps | `organicmaps/organicmaps` | Full iOS build & runtime qualification |
| 11 | `apps/11-wireguard-apple/` | WireGuard for Apple Platforms | `WireGuard/wireguard-apple` | Full iOS build & runtime qualification |
| 12 | `apps/12-nextcloud-ios/` | Nextcloud for iOS | `nextcloud/ios` | Full iOS build & runtime qualification |
| 13 | `apps/13-home-assistant-ios/` | Home Assistant for Apple Platforms | `home-assistant/iOS` | Full iOS build & runtime qualification |
| 14 | `apps/14-wikipedia-ios/` | Wikipedia for iOS | `wikimedia/wikipedia-ios` | Full iOS build & runtime qualification |
