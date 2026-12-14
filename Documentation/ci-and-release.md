# CI and release pipeline

## Current pipeline

| Workflow | Starts on | Runs |
| --- | --- | --- |
| GitHub PR Checks | PRs targeting `main` that change `PumpSync/` or `PumpSync.xcodeproj/` | **PR Checks** (Linux): one SwiftLint pass for formatting and code quality, Semgrep, script checks including simulated capture failures, test allocation and SwiftUI boundary checks. **iOS Unit Tests** (hosted `xcode-27` runner, after PR Checks passes): the `PumpSyncTests` unit tests only. Other PRs start no GitHub checks. |
| Routine local tests | Run `Scripts/ios/run-tests.sh` on iPhone 17 with iOS 27.2 by default | [Unit tests and relevant UI flows](../AGENTS.md#testing-guidelines). The script prints the path to the raw test log. |
| Local release preflight | Run `Scripts/ios/run-full-tests.sh` or `run-focused-tests.sh` | Local test logs and result bundles. The full suite includes the Dynamic Type checks. |
| [PumpSync Internal TestFlight](https://appstoreconnect.apple.com/teams/1f3fb703-e0b0-42fc-bc0b-d00a3bfdf58e/xcode-cloud/products/2E9036C0-9B68-4B35-9F7C-1867AB66EAC1/workflows/0549B95A-6802-4DE6-8A2E-0D79DF62DD1A) | Manual on `main` | Required `PumpSync Smoke` tests, a clean internal-only `PumpSync Beta` archive, and automatic TestFlight distribution to **Internal Testers**. |
| [PumpSync Release Candidate](https://appstoreconnect.apple.com/teams/1f3fb703-e0b0-42fc-bc0b-d00a3bfdf58e/xcode-cloud/products/2E9036C0-9B68-4B35-9F7C-1867AB66EAC1/workflows/62e8529f-3823-4866-ba93-0f7a82d14eac) | Manual on `main` | Required full `PumpSync` simulator suite and a clean `PumpSync` Release archive eligible for App Store Connect. External TestFlight promotion and App Store submission are manual. |

Cloud uses Latest Release Xcode and macOS, with an iPhone SE (3rd generation) on the latest simulator runtime from the selected Xcode. Xcode Cloud no longer tests pull requests: on December 5, 2026 the **PumpSync PR Tests** workflow was disabled in App Store Connect because it started too many Cloud builds. GitHub Actions runs only unit tests; UI tests run locally or in the Xcode Cloud release workflows. PumpSync has two active Xcode Cloud workflows, both manual. On December 5, 2026 the `PumpSync Cloud Smoke` scheme was renamed `PumpSync Smoke`; the Internal TestFlight test action must select the new name.

PR Checks pins GitHub Actions to full upstream commits and the SwiftLint and Semgrep images to registry digests. When upgrading, confirm the release tag and commit in the action repository or update both the image tag and the digest from its registry. The Semgrep rules come from the current `p/swift` registry policy.

The GitHub iOS Unit Tests job selects the newest stable Xcode on the runner (27.2 or newer), installs the pinned XcodeGen 2.48.0, checks for changed or untracked generated project files and shared schemes, runs `run-tests.sh -only-testing:PumpSyncTests` on iPhone 17 with the latest runtime available to the hosted runner, and uploads the log and summary for every run and the result bundle for failed runs. A newer push to the same PR cancels the run in progress. The public repository runs on standard GitHub-hosted runners, which do not use paid Actions minutes. GitHub runs no UI tests: a full UI run took about 80 minutes on the hosted runner (build 16 minutes, suite 53 minutes, then the Dynamic Type passes).

Before starting either distribution workflow, run the [full local preflight](../AGENTS.md#release-preflight) on the exact release revision, including the iOS 27.0 compact-device accessibility checks. Verify the GitHub PR Checks and, for code changes, iOS Tests results. After a distribution run, verify the archive and processed build in App Store Connect. For an internal candidate, verify linkage to **Internal Testers**. For a release candidate, select the processed build in App Store Connect when you are ready to add it to external TestFlight or submit it for App Review. The workflow has no distribution post-action.

## Shortcut metadata in Debug

On Xcode 27.2, the app and SwiftUI preview libraries can write the same linker dependency file. When `__preview.dylib` writes last, Xcode can skip App Intents extraction and leave **Open PumpSync** out of the build. The app target sets `LM_FORCE_LINK_GENERATION` in Debug to run the extractor even in that case. SwiftUI previews, diagnostics, Beta and Release keep their default behavior.

After changing Xcode versions, test Debug builds with coverage both on and off. Check the build log for App Intents extraction and run `AppStartupTests/testShortcutRequiresLocalUnlockBeforeOpeningPumpSync` to check that the app contains shortcut metadata and requires local authentication. Retire the workaround when normal extraction works for both linker orders.

## Local command-line release (alternative to Xcode Cloud)

### What it is

This is the **PumpSync Internal TestFlight** workflow done by hand on your Mac: test, archive the `PumpSync Beta` build, sign it for App Store Connect, upload it, and let TestFlight hand it to **Internal Testers**. It is how apps shipped before Xcode Cloud, either through Xcode's Organizer (**Product > Archive**, then **Distribute App**) or with the same `xcodebuild` commands run from a script or a CI server. An App Store Connect API key replaces the interactive Apple ID sign-in, so the commands run without prompts.

Use it only when Xcode Cloud cannot start and Eric has authorized a local delivery. Compared with the Cloud workflow:

- Tests run locally (`run-full-tests.sh`), not in Cloud. A CLI build is not evidence of a passing Cloud run.
- You choose the build number. Xcode Cloud numbers its own builds, so the next Cloud build number must be higher than any CLI upload.
- `testFlightInternalTestingOnly` keeps the build internal. The **Internal Testers** group normally picks it up automatically; the Cloud post-action does not run.

### Prerequisites

- A clean, pushed `main` checkout of the exact release revision, with a passing `bash Scripts/ios/run-full-tests.sh` on that revision.
- The team API key (`.p8` file, key ID and issuer ID) and the dedicated signing keychain under `~/.appstoreconnect/`. Never commit them or copy their contents into logs or documentation.
- An unused build number: higher than every build already uploaded in App Store Connect and every Xcode Cloud build number.

### Commands

Replace each `<...>` placeholder. Run from the repository root.

```sh
# Credentials and output location
ASC_KEY_ID="<KEY_ID>"
ASC_ISSUER_ID="<ISSUER_ID>"
ASC_KEY_PATH="$HOME/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID}.p8"
SIGNING_KEYCHAIN="$HOME/.appstoreconnect/<SIGNING_KEYCHAIN>.keychain-db"
BUILD_NUMBER="<NEXT_UNUSED_BUILD_NUMBER>"
OUT="TestResults/cli-release-$BUILD_NUMBER"
AUTH=(-allowProvisioningUpdates
      -authenticationKeyPath "$ASC_KEY_PATH"
      -authenticationKeyID "$ASC_KEY_ID"
      -authenticationKeyIssuerID "$ASC_ISSUER_ID")
mkdir -p "$OUT"

# System tools first: Homebrew's rsync breaks IPA packaging.
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
security unlock-keychain "$SIGNING_KEYCHAIN"

# 1. Archive the Beta configuration
xcodegen generate
xcodebuild archive -project PumpSync.xcodeproj -scheme "PumpSync Beta" -configuration Beta \
  -destination "generic/platform=iOS" -archivePath "$OUT/PumpSync.xcarchive" \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" "${AUTH[@]}" 2>&1 | tee "$OUT/archive.log"
! grep -E '(^|[[:space:]])(warning|error):' "$OUT/archive.log"

# 2. Export a signed IPA to inspect
for destination in export upload; do
  cat > "$OUT/$destination-options.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>$destination</string>
  <key>teamID</key><string>QS3GC3CT43</string>
  <key>signingStyle</key><string>automatic</string>
  <key>testFlightInternalTestingOnly</key><true/>
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>uploadSymbols</key><true/>
</dict></plist>
PLIST
done
xcodebuild -exportArchive -archivePath "$OUT/PumpSync.xcarchive" \
  -exportOptionsPlist "$OUT/export-options.plist" -exportPath "$OUT/export" \
  "${AUTH[@]}" 2>&1 | tee "$OUT/export.log"

# 3. Inspect the IPA: signature, version, bundle ID, entitlements, background tasks
rm -rf "$OUT/ipa" && unzip -q "$OUT"/export/*.ipa -d "$OUT/ipa"
APP="$(echo "$OUT"/ipa/Payload/*.app)"
codesign --verify --deep --strict --verbose=2 "$APP"
plutil -extract CFBundleIdentifier raw "$APP/Info.plist"
plutil -extract CFBundleShortVersionString raw "$APP/Info.plist"
plutil -extract CFBundleVersion raw "$APP/Info.plist"        # must equal $BUILD_NUMBER
plutil -p "$APP/Info.plist" | grep -A3 BGTaskSchedulerPermittedIdentifiers
codesign -d --entitlements - "$APP"                            # HealthKit entitlement present

# 4. Upload the same archive to App Store Connect
xcodebuild -exportArchive -archivePath "$OUT/PumpSync.xcarchive" \
  -exportOptionsPlist "$OUT/upload-options.plist" -exportPath "$OUT/upload" \
  "${AUTH[@]}" 2>&1 | tee "$OUT/upload.log"
```

`TestResults/` is ignored by Git, so the archive, logs and IPA stay local.

### After upload

Check `upload.log` and the App Store Connect build page for upload errors or warnings. Wait until the exact build shows as `VALID` and internal-only, then confirm it is in the **Internal Testers** group and in beta testing. Add only that build to the group if it did not appear automatically. Before the next **PumpSync Internal TestFlight** run, make sure the Cloud build number will be higher than `$BUILD_NUMBER`.
