# Brave 1.101.65 on my iPhone X

I backported Brave 1.101.65 to iOS 16 and confirmed that r3 opens after installing it with Sideloadly on my iPhone X running iOS 16.7.16. The backport uses a separate bundle ID so it can be installed alongside my [Brave 1.79.124 v2 build](https://github.com/wopeful/brave-ios16-v2/releases/tag/v1.79.124-v2).

## Install r3

1. Download `Brave-1.101.65-iOS16-r3.ipa` from the [r3 release](../../releases/tag/v1.101.65-r3).
2. Open the IPA in Sideloadly and sign it for your device.
3. Keep the backport's separate bundle ID, `com.brave.ios.browser.ios16backport`, or reuse the same Sideloadly settings if you're replacing an earlier 1.101.65 test build.
4. Open the new Brave app on your iPhone.

The app and BraveCore target iOS 16.4. This build omits the system password AutoFill provider extension. My device test covered installation and launch on the iPhone X.

## What I changed

- I lowered the deployment target in Chromium and the Xcode project and backported newer APIs used for UIKit trait updates, SwiftUI navigation and link handling, widgets, and Sync camera rotation.
- I fixed the first startup crash by restoring Chromium's base, scale-specific, and locale resource packs. The original package was missing them, so Chromium stopped while loading its locale.
- I fixed the next startup crash in `WindowProtection`. The app called UIKit's `UIScene.systemProtectionManager` while opening its first window. On iOS 16, r3 uses Brave's existing passcode and Face ID flow. The source patch gates the system protection manager behind an iOS 18 availability check.

## Build and package provenance

I built the base app on Apple Silicon from [Brave Core `484fba21`](https://github.com/brave/brave-core/commit/484fba21b2efdb19dd9318760bcfa0650394555f) and [Chromium 159.0.8154.59](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.59). [Base build](https://github.com/wopeful/brave-ios16-build/actions/runs/53275802048)

For the tested r3 IPA, I restored 56 matching resource packs from Brave's upstream 1.101.65 IPA and patched three lookups in the built app to use the existing fallback. The final source patches include both fixes. The **Build Brave iOS 16 backport** workflow builds the packs from source and uploads a separate unsigned IPA and build log. [Source build with both fixes](https://github.com/wopeful/brave-ios16-build/actions/runs/53282695400)

I checked the r3 archive, arm64 slices, app and extension identifiers and versions, minimum OS versions, and bundled Chromium resources. The download's SHA-256 is listed in [SHA256SUMS](SHA256SUMS).

The [Brave patch](patches/brave-1.101.65-ios16-backport-wip.patch) follows the [Mozilla Public License](LICENSE). The [Chromium patch](patches/chromium-ios16.patch) follows the [Chromium license](LICENSE.chromium).
