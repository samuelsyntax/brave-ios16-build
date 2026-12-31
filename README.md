# Brave 1.101.65 for iOS 16

This project builds an experimental Brave 1.101.65 backport for an iPhone X running iOS 16.7.16. The source patches target Brave Core commit `484fba21b2efdb19dd9318760bcfa0650394555f` and Chromium `159.0.8154.59`.

The Actions workflow uses GitHub's standard macOS runner. A successful build uploads an unsigned arm64 IPA for signing with Sideloadly. It targets iOS 16.4 or later, uses the separate bundle ID `com.brave.ios.browser.ios16backport`, and builds without the system credential-provider extension. Device installation and launch still need verification.

The Brave changes follow the upstream [Mozilla Public License](https://github.com/brave/brave-core/blob/v1.101.65/LICENSE). The Chromium changes follow the upstream [Chromium license](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.59/LICENSE).
