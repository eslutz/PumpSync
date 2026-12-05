# Repository Guidelines

## Project Structure & Module Organization

This repository owns the SwiftUI iOS app, App Store/TestFlight material, and iOS CI. Application code is in `PumpSync/Sources/`, grouped into `App`, `Health`, `Networking`, `Storage`, `Sync`, `Tandem`, and `UI`. Unit tests live in `PumpSyncTests/`. UI and screenshot tests live in `PumpSyncUITests/`. Store submission assets and reference material belong in `Documentation/app-store/`. Design screens and the design system (tokens, brand book and component guidelines) live in `Design/`; see `Design/README.md` before changing colours, type or shared setup and Sync components. `project.yml` is the XcodeGen source of truth.

Do not add backend code, Dockerfiles, Bicep, deployment workflows, or backend runbooks here.

## Build, Test, and Development Commands

```sh
xcodegen generate
xcodebuild -list -project PumpSync.xcodeproj
xcodebuild test -project PumpSync.xcodeproj -scheme PumpSync \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=latest'
```

Regenerate after changing `project.yml`; do not hand-edit generated project or scheme files. Keep raw `xcodebuild` output available when diagnosing failures.

GitHub Actions PR Checks runs lint, formatting and static validation on Linux, then an **iOS Tests** job on the hosted `xcode-27` runner that runs `bash Scripts/ios/validate-cloud-tests.sh`. Both run only for PRs that change `PumpSync/` or `PumpSync.xcodeproj/`; run the scripts locally for test-, project.yml- or script-only changes. Xcode Cloud runs only the two manual release workflows; it does not test PRs. See the [pipeline guide](Documentation/app-store/xcode-cloud/README.md#current-pipeline). Before an iOS release, and on a Mac when you want results before pushing, run `bash Scripts/ios/validate-cloud-tests.sh`. The script requires the latest stable Xcode (27.2 or newer) and uses the iOS 27.0 runtime for compact-device coverage. Select the iPhone SE (3rd generation) using the local simulator policy below. The script runs the full suite without test filters through `validate-tests.sh`, then checks connection recovery, typography, and final-content reachability at standard and maximum accessibility text sizes. These checks verify the actual UIKit text category, label growth and scroll access to the final line of content. The script changes the actual simulator text setting and restores it on exit; launch-environment variables alone are insufficient evidence of a Dynamic Type check. It preserves raw logs, result bundles, and environment/source details in ignored `TestResults/`. A focused or larger-device pass cannot replace the first full run. After a full run fails, locally or in iOS Tests, fix the cause and rerun only the failed tests plus any new or changed tests with `bash Scripts/ios/validate-focused-tests.sh [--text-size <size>] -only-testing:<id>...`, once for each text size where they failed; do not rerun the whole script or use **Re-run jobs** on a failed iOS Tests run. The focused script uses the same iPhone SE (3rd generation) and iOS 27.0 simulator. Without a Mac, start PR Checks manually (**Run workflow**, or `POST /repos/eslutz/PumpSync/actions/workflows/pr-checks.yml/dispatches`) on the PR branch with the space-separated test identifiers and text size. A new push to the PR still runs the full suite, because that run is the merge gate. Rerunning an unchanged failure until it passes is not a fix. When changing the validation environment, record the local toolchain and runtime. Use `validate-tests.sh` for development checks on additional destinations. All three scripts reject build-tool warnings as well as failures. All targets and configurations treat Swift and Clang compiler warnings as errors through `project.yml`; do not override this gate. Neither local preflight nor the GitHub runner can guarantee an identical Xcode Cloud host or distribution result.

### Local simulator selection

Do not create project-, app-, run-, or test-specific simulators. For local iPhone and iPad tests, accessibility checks, and screenshots, reuse an available simulator matching the required device type and OS runtime. Prefer the stock model name. If the only match has been renamed, reuse it. Create a simulator only when that device type and runtime combination is missing, and use the stock model name.

## Coding Style & Naming Conventions

Use four-space indentation and standard Swift naming: `UpperCamelCase` types, `lowerCamelCase` properties/functions, and filenames matching their primary type. Keep SwiftUI views small, move side effects into services or coordinators, and preserve existing dependency-injection patterns. The direct importer uses regional Tandem Source endpoints.

Use SwiftUI for app views and styles. Keep UIKit system calls for clipboard privacy and diagnostics in `PumpSync/Sources/App/AppSystemServices.swift`. XCTest may use UIKit for simulator instrumentation. PR Checks runs `Scripts/tests/validate-swiftui-boundary.py` to enforce the app boundary.

## Testing Guidelines

Use XCTest. Name files `FeatureTests.swift` and test methods for observable behavior. Add focused tests for sync, storage, authentication, and UI-state changes. Use `OS=latest` simulator destinations and run `git diff --check` before committing.

## Commit & Pull Request Guidelines

Use concise imperative subjects, optionally prefixed with `fix:`, `docs:`, or `refactor:`. Keep commits scoped to one concern. Pull requests must explain user-visible behavior, list validation, link issues when relevant, and include screenshots for UI or App Store asset changes.

## Security & Configuration

Never commit credentials, service tokens, signing material, or live user health data. Keep Tandem credentials device-only in Keychain. Use synthetic Tandem responses for automated tests, including the HealthKit write-boundary checks.

## Related Project Guides

- [Backend](../PumpSync.backend/AGENTS.md)
- [Website](../PumpSync.website/AGENTS.md)
- [Wiki](../PumpSync.wiki/AGENTS.md)
