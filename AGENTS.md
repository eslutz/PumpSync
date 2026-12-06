# Repository Guidelines

## Project Structure & Module Organization

This repository owns the SwiftUI iOS app, App Store/TestFlight material, and iOS CI. Application code is in `PumpSync/Sources/`, grouped into `App`, `Health`, `Networking`, `Storage`, `Sync`, `Tandem`, and `UI`. Unit tests live in `PumpSyncTests/`. UI and screenshot tests live in `PumpSyncUITests/`. Store submission assets and reference material belong in `Documentation/app-store/`. Designs are not kept in this repository. The screen designs (iPhone and iPhone Duo, light and dark) are in the PumpSync design canvas on claude.ai (https://claude.ai/artifact/9Yf7ueQyhaZpKo7knsbRnn). The design system (tokens, brand book and component guidelines) is the PumpSync Design System artifact (https://claude.ai/artifact/FgYzGU6GoFfQa9mDGdy42S). Read both before changing colours, type or shared setup and Sync components, and update the canvas when the implementation changes a design. The SwiftUI code and the asset catalog stay the source of truth for what ships. `project.yml` is the XcodeGen source of truth.

Do not add backend code, Dockerfiles, Bicep, deployment workflows, or backend runbooks here.

## Build, Test, and Development Commands

```sh
xcodegen generate
xcodebuild -list -project PumpSync.xcodeproj
xcodebuild test -project PumpSync.xcodeproj -scheme PumpSync \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=latest'
```

Regenerate after changing `project.yml`; do not hand-edit generated project or scheme files. Keep raw `xcodebuild` output available when diagnosing failures.

GitHub Actions PR Checks runs lint, Semgrep and static validation on Linux, then an **iOS Unit Tests** job on the hosted `xcode-27` runner that runs only the `PumpSyncTests` unit tests. Both run only for PRs that change `PumpSync/` or `PumpSync.xcodeproj/`. GitHub Actions never runs UI tests: they run locally or in the two manual Xcode Cloud release workflows, and Xcode Cloud does not test PRs. See the [pipeline guide](Documentation/ci-and-release.md#current-pipeline). For app or UI changes, and before an iOS release, commit and push, then run `bash Scripts/ios/run-full-tests.sh` on that clean checkout. It and `run-focused-tests.sh` post the **UI Tests (local)** status on the pushed commit with the signed-in `gh` CLI, which shows as a check on the PR; they skip reporting, with a notice, when the tree has uncommitted changes or HEAD is not pushed. The script requires the latest stable Xcode (27.2 or newer) and uses the iOS 27.0 runtime for compact-device coverage. Select the iPhone SE (3rd generation) using the local simulator policy below. The script runs the full suite without test filters through `run-tests.sh`, then checks connection recovery, typography, and final-content reachability at standard and maximum accessibility text sizes. These checks verify the actual UIKit text category, label growth and scroll access to the final line of content. The script changes the actual simulator text setting and restores it on exit; launch-environment variables alone are insufficient evidence of a Dynamic Type check. It preserves raw logs, result bundles, and environment/source details in ignored `TestResults/`. A focused or larger-device pass cannot replace the first full run. After a full run fails, fix the cause and rerun only the failed tests plus any new or changed tests with `bash Scripts/ios/run-focused-tests.sh [--text-size <size>] -only-testing:<id>...`, once for each text size where they failed; do not rerun the whole script. The focused script uses the same iPhone SE (3rd generation) and iOS 27.0 simulator. Rerunning an unchanged failure until it passes is not a fix. When changing the validation environment, record the local toolchain and runtime. Use `run-tests.sh` for development checks on additional destinations. All three scripts reject build-tool warnings as well as failures. All targets and configurations treat Swift and Clang compiler warnings as errors through `project.yml`; do not override this gate. Neither local preflight nor the GitHub runner can guarantee an identical Xcode Cloud host or distribution result.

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
