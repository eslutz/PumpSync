# Repository Guidelines

## Project Structure & Module Organization

This repository owns the SwiftUI iOS app, App Store/TestFlight material, and iOS CI. Application code is in `PumpSync/Sources/`, grouped into `App`, `Health`, `Networking`, `Storage`, `Sync`, `Tandem`, and `UI`. Unit tests live in `PumpSyncTests/`. UI and screenshot tests live in `PumpSyncUITests/`. Store submission assets and reference material belong in `Documentation/app-store/`. `project.yml` is the XcodeGen source of truth.

## Build, Test, and Development Commands

```sh
xcodegen generate
xcodebuild -list -project PumpSync.xcodeproj
bash Scripts/ios/run-tests.sh -only-testing:PumpSyncTests
# Example of a focused launch check
bash Scripts/ios/run-tests.sh -only-testing:PumpSyncUITests/PumpSyncUITests/testAppLaunches
```

Regenerate after changing `project.yml`; do not hand-edit generated project or scheme files. Keep raw `xcodebuild` output available when diagnosing failures.

GitHub Actions runs SwiftLint, Semgrep, static checks and the unit suite on pull requests that change `PumpSync/` or `PumpSync.xcodeproj/`. GitHub Actions runs no UI tests. Run UI tests locally or through the two manual Xcode Cloud release workflows. Xcode Cloud does not test pull requests. See the [pipeline guide](Documentation/ci-and-release.md#current-pipeline) and [routine testing guidelines](#testing-guidelines).

Use the latest stable Xcode (27.2 or newer). Keep raw logs for diagnosis. Local scripts reject build and test warnings as well as failures. Keep the Swift and Clang warnings-as-errors settings in `project.yml` enabled. Verify Xcode Cloud builds and distribution separately.

### Release preflight

For distribution, use a clean checkout of the exact release revision pushed to the remote. On that checkout, run `bash Scripts/ios/run-full-tests.sh`. This release check uses iPhone SE (3rd generation) on iOS 27.0. Follow the simulator selection policy below. Run the unfiltered suite before focused release checks. A larger device cannot cover the compact layout.

- The script also checks connection recovery, typography and final-content reachability at standard and maximum accessibility text sizes. It changes the simulator text setting, verifies UIKit’s category, checks label growth and scrolling, then restores the setting. Launch arguments alone cannot verify Dynamic Type.
- The scripts save raw logs, result bundles and source and environment details in ignored `TestResults/`. Record the toolchain and runtime when the environment changes.
- After a failure, fix its cause. Run `bash Scripts/ios/run-focused-tests.sh [--text-size <size>] -only-testing:<id>...` on the same compact simulator for failed, new and changed cases at each affected size. Do not repeat the whole suite or retry an unchanged failure until it passes.

### Local simulator selection

Do not create project-, app-, run-, or test-specific simulators. For local iPhone and iPad tests, accessibility checks, and screenshots, reuse an available simulator matching the required device type and OS runtime. Prefer the stock model name. If the only match has been renamed, reuse it. Create a simulator only when that device type and runtime combination is missing, and use the stock model name. The one exception is `iPad Pro 13-inch (M5) App Previews`, which `Scripts/ios/record-app-previews.sh` creates and rearranges for the multitasking App Store preview; see [App Store previews](Documentation/app-store/app-previews/README.md).

## Coding Style & Naming Conventions

Use four-space indentation and standard Swift naming: `UpperCamelCase` types, `lowerCamelCase` properties/functions, and filenames matching their primary type. Keep SwiftUI views small, move side effects into services or coordinators, and preserve existing dependency-injection patterns. The direct importer uses regional Tandem Source endpoints.

Use SwiftUI for app views and styles. Keep UIKit system calls for clipboard privacy and diagnostics in `PumpSync/Sources/App/AppSystemServices.swift`. XCTest may use UIKit for simulator instrumentation. PR Checks runs `Scripts/tests/validate-swiftui-boundary.py` to enforce the app boundary.

## Testing Guidelines

Use XCTest. Name files `FeatureTests.swift` and test methods for observable behavior. Add focused tests for sync, storage, authentication, and UI-state changes. Run `git diff --check` before committing.

Use iOS 27.2 for routine local verification. `Scripts/ios/run-tests.sh` defaults to iPhone 17 on that runtime. Override `PUMPSYNC_TEST_DESTINATION` for a particular device or runtime.

- After a fix, run the unit suite and the affected UI tests. For layout and VoiceOver, choose the screen, device and accessibility settings that exercise the change.
- For sign-in, shared navigation, sync or HealthKit, check the affected end-to-end flows. Cover the first import, a repeat without duplicates and denied or interrupted access with synthetic fixtures where relevant.
- Reproduce failures and rerun the affected tests after the fix. Reuse a passing full run if it covers the final code. Otherwise batch meaningful changes, run the full scheme once on iOS 27.2 and do a short compatibility check on the oldest available supported iOS 26 runtime.
- The compact-device release checks above remain separate from routine verification.

## Commit & Pull Request Guidelines

Use concise imperative subjects, optionally prefixed with `fix:`, `docs:`, or `refactor:`. Keep commits scoped to one concern. Pull requests must explain user-visible behavior, list validation, link issues when relevant, and include screenshots for UI or App Store asset changes.

## Security & Configuration

Never commit credentials, service tokens, signing material, or live user health data. Keep Tandem credentials device-only in Keychain. Use synthetic Tandem responses for automated tests, including the HealthKit write-boundary checks.

## Related Project Guides

- [Website](../PumpSync.website/AGENTS.md)
- [Wiki](../PumpSync.wiki/AGENTS.md)
