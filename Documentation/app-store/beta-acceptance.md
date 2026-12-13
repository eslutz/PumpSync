# Beta acceptance checklist

Use this checklist to accept a TestFlight candidate before wider release. The app connects directly to the tester’s Tandem account. Testers sign in with their own Tandem credentials. Record the source commit, build number, validation results, and tester confirmation separately. Use only synthetic data in CI.

1. On a clean, pushed checkout of the candidate revision, run `bash Scripts/ios/run-full-tests.sh`, using the [local simulator selection policy](../../AGENTS.md#local-simulator-selection). Inspect the full suite and both compact-device Dynamic Type checks. Verify the signed Beta archive includes the expected bundle identifier, HealthKit entitlement and background task configuration.
2. Start [PumpSync Internal TestFlight](../ci-and-release.md#current-pipeline) manually on `main`. Verify that the archive corresponding to the tested source is processed and assigned to the existing internal group. Record the build number actually assigned by Apple.
3. On an existing installation, note the last successful sync and concentration, then install the candidate over it. Reconnect the saved Tandem account in the foreground. Confirm account, concentration, permissions, and history. Removing credentials must stop sync. A new or replacement account must use its own initial range.
4. On a fresh installation, tap **Get started**, connect to Tandem and grant the intended Health write permissions. Confirm the actual pump concentration and choose the initial history range. Relaunch before starting and verify the choice is retained and no import has begun. Tap **Start first import**. Check the saved region under **Settings → Tandem account**. Verify the source, units, timestamps and quantities for representative records in Apple Health against Tandem. Repeat the overlapping import and verify previously saved samples appear once.
5. Reopen PumpSync within an hour of a successful sync and verify the history has no new attempt. Tap **Sync now** and verify it starts an import immediately if Tandem is accepting requests. Confirm automatic sync can run once the hour has elapsed. After an iOS-granted background run on a locked device following first unlock, inspect the local diagnostics and verify the Health results after unlocking. Record the trigger, counts, and Health/ledger checkpoints. A scheduled request alone leaves this check pending.
6. Open **Settings → Support and diagnostics → Inspect source data** and refresh. Confirm inspection leaves sync history and Health writes untouched. Verify diagnostics report safe operation stages and counts. Keep personal records, identifiers and passwords out of release evidence.
7. In Settings, change **Show history for** between 7, 14, and 30 days. The choice limits the visible history, and the app retains up to 30 days of attempts on the device. In Sync, check the result and retrieval and duplicate counts. Open Sync details to check the trigger and retrieval window. Older attempts may lack a recorded window. Verify the last row remains reachable with **Sync now** at the top right of the Sync screen. Check that account setup and Health access recovery offer their primary action above the tab bar. In **Support and diagnostics**, use **Share support bundle** and verify the export contains redacted diagnostic information.

Start live acceptance with a tester’s US account. Record EU fixture coverage separately from any later live EU run.

## Acceptance record: 2026-12-03

Eric accepted this candidate on a local simulator pass, with no TestFlight build.

- Source: `b6e9941` (automatic Tandem region detection, PR #11). Main at `84f126b` adds only documentation.
- Validation: `Scripts/ios/validate-cloud-tests.sh`, unfiltered, Xcode 27.2, iPhone SE (3rd generation), iOS 27.0. 213 of 213 tests passed. Dynamic Type at Large passed 4 of 4, and at the largest accessibility size 4 of 4. The source hash was unchanged during the run.
- Archive (checked on `de493d4`, before region detection): bundle `dev.ericslutz.PumpSync`, 1.0.0 (37), HealthKit entitlement present, background task `dev.ericslutz.PumpSync.daily-sync`, background mode `fetch`.
- Not run: steps 2 to 7 (TestFlight assignment, upgrade and fresh install on a physical iPhone, Health values compared against Tandem, locked-device background sync, live EU sign-in). These remain open for a later device run.
