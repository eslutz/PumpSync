# PumpSync iOS

PumpSync is the iOS app that syncs Tandem Source insulin and carbohydrate data into Apple Health.

PumpSync runs on iPhone and iPad. It signs in to Tandem Source, reads pump logs and converts them to HealthKit samples on the device. It has no PumpSync server dependency.

## Repository Layout

- `PumpSync/`: SwiftUI app sources, resources, entitlements, and app configuration.
- `PumpSyncTests/`: unit tests.
- `PumpSyncUITests/`: UI tests and screenshot automation entry points.
- `project.yml`: XcodeGen source of truth for schemes, configurations, build settings, entitlements, and generated project files.
- `Documentation/app-store/`: App Store metadata, screenshots, accessibility notes, and review assets.
- `Documentation/legal/`: pointers to the website's Privacy Policy, Terms of Use, and Account/Data Deletion pages, plus repo-local App Store privacy notes.
- `Scripts/ios/`: iOS screenshot capture scripts.

## Direct sync

On the Sync tab, tap **Get started** and sign in with Tandem Source. PumpSync tries the regional service that matches the device first and the other only if Tandem rejects sign-in. Tap **Continue** to choose Apple Health write permissions. Confirm the insulin concentration, choose a history range and tap **Start first import**. Setup waits for this action, including after a relaunch. Switching accounts or disconnecting clears the concentration confirmation and resets the first import range. Updating the password for the same account preserves both settings.

After the first successful import, manual sync, app-open catch-up and background refresh use the same importer. Automatic sync waits one hour after the last successful sync. **Sync now** bypasses that local window, subject to Tandem’s rate limits. PumpSync requests background refresh after a successful import and cancels pending requests when you disconnect. iOS controls when a refresh runs.

Sync lists recent outcomes and shows how many records were retrieved, skipped as duplicates, and saved when those counts are available. On Sync or in Settings, **Show history for** filters the timeline to 7, 14, or 30 days. It defaults to 7 days, with up to 30 days retained locally. Open **Sync details** for the trigger, import counts, and the Tandem retrieval window when recorded. Both **Start first import** and **Sync now** appear as **Started manually**. A result containing only duplicates is distinct from an empty response. A warning about older history outside the 14-day import window remains on the latest result even when no records were saved or the result becomes stale. **Settings → Support and diagnostics** contains source record inspection, event logs, and the support bundle.

The app keeps credentials in device-only Keychain. Only Tandem’s regional services receive them. Setup can try both regions. Later syncs use the region that accepted the sign-in. Tandem sessions and downloaded records are processed in memory. HealthKit stores the permitted samples. A device-local ledger of keyed identifiers helps prevent repeats. For new imports the ledger also checks the record type, pump assignment, reported amount and duration. It can recognize a repeated basal interval after a change of time zone. A separate Keychain key protects the saved concentration, sync state and app event log. If PumpSync cannot verify the protected data it pauses syncing. See [Connection recovery](Documentation/connection-recovery.md). The app hides private screens in the background and limits sync events in diagnostics and exports to the current account.

See the [internal beta acceptance instructions](Documentation/app-store/beta-acceptance.md) for validation and release evidence.

## Generate Project

Use XcodeGen 2.48.0 to match the version pinned in iOS CI.

```sh
xcodegen generate
```

Do not hand-edit generated Xcode project or scheme files unless XcodeGen cannot represent a setting.

## Build And Test

GitHub Actions PR Checks runs lint, static validation and the unit tests for PRs that change app code. Xcode Cloud runs the manual internal TestFlight and release candidate workflows. See the [pipeline guide](Documentation/ci-and-release.md#current-pipeline).

Use `Scripts/ios/run-tests.sh` for routine local checks on iPhone 17 with iOS 27.2. Set `PUMPSYNC_TEST_DESTINATION` to choose a different destination. The [testing guide](AGENTS.md#testing-guidelines) covers focused UI checks and iOS 26 compatibility. Keep the raw `xcodebuild` output for diagnosis.

```sh
xcodebuild -list -project PumpSync.xcodeproj
bash Scripts/ios/run-tests.sh -only-testing:PumpSyncTests
# Example of a focused launch check
bash Scripts/ios/run-tests.sh -only-testing:PumpSyncUITests/PumpSyncUITests/testAppLaunches
```

Before pushing a candidate or starting Xcode Cloud, run:

```sh
bash Scripts/ios/run-full-tests.sh
```

Use Xcode 27.2 or later with a Swift 6.4.x compiler. The app and both test targets use Swift 6 language mode. Local test runners, GitHub Actions and Xcode Cloud verify the compiler before building. The local preflight runs the full suite on iPhone SE (3rd generation) with iOS 27.0, then checks navigation and layout at standard and maximum accessibility text sizes. It rejects build warnings and saves the exact Xcode version, runtime, source hashes and test results under ignored `TestResults/`. Give each local run its own results directory. The runners protect existing evidence and check that the original simulator text size was restored. Record physical-device, Xcode Cloud and distribution results separately. Follow the [local simulator selection policy](AGENTS.md#local-simulator-selection) for all iPhone and iPad test destinations.

## License

PumpSync source is available under the [PolyForm Noncommercial License 1.0.0](LICENSE.md).
