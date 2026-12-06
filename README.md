# PumpSync iOS

PumpSync is the iOS app that syncs Tandem Source insulin and carbohydrate data into Apple Health.

The direct-client candidate connects the iPhone to Tandem Source. The app handles authentication, reads pump logs, and converts them to HealthKit samples. The app has no PumpSync server dependency.

## Repository Layout

- `PumpSync/`: SwiftUI app sources, resources, entitlements, and app configuration.
- `PumpSyncTests/`: unit tests.
- `PumpSyncUITests/`: UI tests and screenshot automation entry points.
- `project.yml`: XcodeGen source of truth for schemes, configurations, build settings, entitlements, and generated project files.
- `Documentation/app-store/`: App Store metadata, screenshots, accessibility notes, and review assets.
- `Documentation/legal/`: pointers to the website's Privacy Policy, Terms of Use, and Account/Data Deletion pages, plus repo-local App Store privacy notes.
- `Scripts/ios/`: iOS screenshot capture scripts.

## Design

Screen designs and the design system are not kept in this repository. They live on claude.ai, in the [PumpSync design canvas](https://claude.ai/artifact/9Yf7ueQyhaZpKo7knsbRnn) (iPhone and iPhone Duo screens, light and dark) and the [PumpSync Design System](https://claude.ai/artifact/FgYzGU6GoFfQa9mDGdy42S). Both are private to the project owner. The SwiftUI code and the asset catalog are the source of truth for what ships.

## Direct sync

On the Sync tab, choose **Connect to Tandem** to sign in with a Tandem Source account. PumpSync finds the account’s region (United States or Europe) by trying the regional service that matches the device first and the other only if Tandem rejects the sign-in, then keeps that region until the account is removed. An upgrade with saved credentials offers **Reconnect to Tandem**. The Sync tab also links to Apple Health setup when write access is needed. Set the insulin concentration in Settings and choose the history range on Sync before the first import. Later manual syncs, app-open catch-up and iOS background refresh use the same importer. Automatic sync waits one hour after the last successful sync. Sync now bypasses that local window, subject to Tandem’s rate limits. iOS schedules background refresh.

Sync lists recent outcomes and shows how many records were retrieved, skipped as duplicates, and saved when those counts are available. Settings → Show sync history filters the activity feed to 7, 14, or 30 days, with 7 as the default and up to 30 days retained locally. Open **Sync details** for the trigger, import counts, and the Tandem retrieval window when recorded. **Settings → Support & diagnostics** contains source record inspection, event logs, and the support bundle.

The app keeps credentials in device-only Keychain. Only Tandem’s regional services receive them: during account setup both may, and afterwards only the region the account was found in. Tandem sessions and downloaded records are processed in memory. HealthKit stores the permitted samples. A device-local ledger of keyed identifiers prevents repeats.

See the [internal beta acceptance instructions](Documentation/app-store/beta-acceptance.md) for validation and release evidence.

## Generate Project

Use XcodeGen 2.48.0 to match the version pinned in iOS CI.

```sh
xcodegen generate
```

Do not hand-edit generated Xcode project or scheme files unless XcodeGen cannot represent a setting.

## Build And Test

GitHub Actions PR Checks runs lint, static validation and the unit tests for PRs that change app code. UI tests run locally, where `Scripts/ios/run-full-tests.sh` reports the result to the PR as the **UI Tests (local)** check. Xcode Cloud owns only the manual internal TestFlight and release candidate workflows. See the [pipeline guide](Documentation/ci-and-release.md#current-pipeline). Use raw `xcodebuild` output for local validation.

```sh
xcodebuild -list -project PumpSync.xcodeproj
xcodebuild test -project PumpSync.xcodeproj -scheme PumpSync -destination 'platform=iOS Simulator,name=iPhone 17,OS=latest'
```

Before pushing a candidate or starting Xcode Cloud, run:

```sh
bash Scripts/ios/run-full-tests.sh
```

Use Xcode 27.2 or later with a Swift 6.4.x compiler. The app and both test targets use Swift 6 language mode. Local test runners, GitHub Actions and Xcode Cloud verify the compiler before building. The local preflight runs the full suite on iPhone SE (3rd generation) with iOS 27.0, then checks navigation and layout at standard and maximum accessibility text sizes. It rejects build warnings and saves the exact Xcode version, runtime, source hashes and test results under ignored `TestResults/`. Record physical-device, Xcode Cloud and distribution results separately. Follow the [local simulator selection policy](AGENTS.md#local-simulator-selection) for all iPhone and iPad test destinations.

## License

PumpSync source is available under the [PolyForm Noncommercial License 1.0.0](LICENSE.md).
