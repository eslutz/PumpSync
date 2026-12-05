# App Store Listing Screenshots

The direct Tandem app produces seven screenshots per platform. The November 5 listing assets document the earlier hosted release.

Before capturing, each script moves all of its platform's existing listing images, including screens no longer captured, into a timestamped zip in the git-ignored `archive/` directory, so only the new set remains.

The iPhone screenshots are captured in light mode from the iPhone 18 Pro Max simulator using the screenshot UI-test fixture at its native `1320 x 2868` resolution. Set the selected simulator's appearance to light before capture and verify the output; the script does not change the simulator's appearance. Captures are not cropped or stretched. The historical `iphone-6-7` filename prefix is retained for upload continuity. Run:

```sh
Scripts/ios/capture-iphone-app-store-screenshots.sh
```

- `iphone-6-7-app-store-listing-01-status-overview.png`: App Store listing screenshot for the initial Sync screen.
- `iphone-6-7-app-store-listing-02-sync-workflow.png`: App Store listing screenshot for the Sync tab workflow.
- `iphone-6-7-app-store-listing-03-settings-pumpsync.png`: App Store listing screenshot for account, Apple Health and import settings.
- `iphone-6-7-app-store-listing-06-tandem-account.png`: App Store listing screenshot for Tandem account setup.
- `iphone-6-7-app-store-listing-07-apple-health.png`: App Store listing screenshot for Apple Health access.
- `iphone-6-7-app-store-listing-08-data-handling.png`: App Store listing screenshot for data handling.
- `iphone-6-7-app-store-listing-09-developer.png`: App Store listing screenshot for diagnostics and support export.

The iPad screenshots are captured from the iPad Pro 13-inch simulator using the screenshot UI-test fixture. Run:

```sh
Scripts/ios/capture-ipad-app-store-screenshots.sh
```

- `ipad-pro-13-app-store-listing-01-status-overview.png`: App Store listing screenshot for the initial Sync screen on iPad.
- `ipad-pro-13-app-store-listing-02-sync-workflow.png`: App Store listing screenshot for the Sync workflow.
- `ipad-pro-13-app-store-listing-03-settings-pumpsync.png`: App Store listing screenshot for account, Apple Health and import settings.
- `ipad-pro-13-app-store-listing-06-tandem-account.png`: App Store listing screenshot for Tandem account setup.
- `ipad-pro-13-app-store-listing-07-apple-health.png`: App Store listing screenshot for Apple Health access.
- `ipad-pro-13-app-store-listing-08-data-handling.png`: App Store listing screenshot for data handling.
- `ipad-pro-13-app-store-listing-09-developer.png`: App Store listing screenshot for diagnostics and support export.

The iPhone Duo screenshots are captured from an iPhone Duo simulator on the newest installed iOS runtime (Xcode 27.1 or later; it reuses an existing one, even if renamed, before creating one) using the same iPhone screenshot test, once per display. App Store Connect treats the two displays as separate screenshot sets: outer `1398 x 2034` and inner `2007 x 2853` (landscape also accepted). XCUITest and `simctl` cannot fold the simulator, so the script pauses before each pass: set the simulator to **Closed** in Device Hub for the outer display, then **Open** for the inner display, and press Return. It sets the simulator to light mode, builds once, and fails if an image does not match the expected size for that display. Run it from an interactive terminal:

```sh
Scripts/ios/capture-iphone-duo-app-store-screenshots.sh
```

For a non-interactive run, such as from an agent, set the fold state first and capture one display per run with `DUO_DISPLAY=outer` (Closed) or `DUO_DISPLAY=inner` (Open).

It writes `iphone-duo-outer-app-store-listing-*.png` and `iphone-duo-inner-app-store-listing-*.png`, with the same seven screens and numbering as the iPhone set.

## November 5, 2026 refresh

iPhone source: frontend `3bf79a6` plus a DEBUG-only policy-test seam, iPhone 18 Pro Max / iOS 27.0 in light mode, using the current Debug screenshot fixture. `testIPhoneAppStoreScreenshots` passed on November 5; result `/tmp/PumpSyncLightIPhone-20261105.xcresult`. Screenshots use isolated fixture data; they do not demonstrate real HealthKit writes, App Attest, or subscription purchase acceptance. Capture acceptance is separate from the pinned release preflight.

iPad source: frontend commit `e5398db`, iPad Pro 13-inch (M5) / iOS 27.0 in light mode, native `2064 x 2752` capture. `testIPadAppStoreScreenshots` passed with no reported build warnings. The nine light-mode iPhone images replaced the dark listing set on November 5; the required medium-display assets inherit the large Dynamic Island set. The nine iPad images remain in their existing order. The old preview video was permanently deleted from Apple's Asset Library with explicit confirmation.
