# App Store Privacy Answers

Last reviewed: 2026-12-03, against source `9524ce7` (version 1.0.0, build setting 37).

This is the worksheet for the App Store Connect **App Privacy** answers. It describes the direct Tandem client: the app talks to Tandem Source from the device, and there is no PumpSync server, account, subscription, or in-app purchase. Re-check it before every TestFlight external review and App Store submission, and whenever networking, storage, diagnostics, dependencies, or the support process change.

The user-facing policy is on the website and must say the same thing:

- Privacy Policy: <https://pumpsync.ericslutz.dev/privacy/>
- Account and Data Deletion: <https://pumpsync.ericslutz.dev/privacy/data-deletion/>

## How Apple decides what to disclose

From [App Privacy Details](https://developer.apple.com/app-store/app-privacy-details/), checked 2026-12-03:

- "Collect" means "transmitting data off the device in a way that allows you and/or your third-party partners to access it for a period longer than what is necessary to service the transmitted request in real time."
- "Data that is processed only on device is not 'collected' and does not need to be disclosed."
- "Third-party partners" are "analytics tools, advertising networks, third-party SDKs, or other external vendors whose code you've added to your app."
- "You are not responsible for disclosing data collected by Apple." This covers App Analytics and crash or diagnostic data that users share with developers through Apple.

## What the app does with data

| Data | Where it goes | Retention | Source |
| --- | --- | --- | --- |
| Tandem username and password | Device-only Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`). Sent over HTTPS only to the selected Tandem region. | Until the user removes the account or deletes the app. | `Storage/SecureKeychainStore.swift`, `Tandem/TandemCredentialStore.swift` |
| Tandem access token and pumper ID | Memory only, for one sign-in and report session. Redirects are never followed with credentials or tokens. | Released when the attempt ends. | `Tandem/DirectTandemDataSource.swift` |
| Raw pump events and converted samples | Downloaded from Tandem into memory. Permitted samples are written to HealthKit. Source inspection shows records without writing or saving them. | Not persisted by PumpSync. Apple Health keeps written samples. | `Sync/SyncCoordinator.swift`, `Health/HealthKitService.swift` |
| Import ledger | `UserDefaults`, as HMAC-SHA256 hashes of Tandem record IDs plus import times. The HMAC key is a device-only Keychain item. | On device until deletion. | `Storage/ImportedSampleLedger.swift` |
| Sync metadata, attempt history, app event log | `UserDefaults`: timestamps, counts, error text, sync window, and initial range. Attempt history keeps up to 30 days. | On device. | `Storage/SyncMetadataStore.swift`, `Sync/SyncAttemptStore.swift`, `App/DiagnosticsLogStore.swift` |
| MetricKit reports | Delivered by iOS to the app and stored in Application Support. | On device. | `App/MetricKitDiagnosticsCollector.swift`, `App/NativeDiagnosticsStore.swift` |
| Support bundle | A redacted text file built only when the user taps **Share support bundle** or **Share all**, then handed to the iOS share sheet. The user chooses the destination. | Outside PumpSync's control once shared. | `App/SupportBundleBuilder.swift`, `UI/DeveloperView.swift` |

HealthKit access is write-only: the app requests share permission for insulin and carbohydrate samples and requests no read types.

Outbound network hosts in the app are limited to Tandem:

- US: `tdcservices.tandemdiabetes.com`, `source.tandemdiabetes.com`, `sso.tandemdiabetes.com`
- EU: `tdcservices.eu.tandemdiabetes.com`, `source.eu.tandemdiabetes.com`

The two former PumpSync service URLs remain in `Storage/SyncMetadataStore.swift` only as strings. Upgrades compare stored sync records against them during migration. No request is sent to them. `Tandem/LegacyConnectionCleanup.swift` deletes old service credentials and preferences after an upgrade.

The app links no third-party SDKs. It has no analytics, advertising, crash-reporting service, or account system.

## Recommended App Store Connect answers

### Data collection

Answer **"Yes, we collect data from this app"** and declare three data types:

| Category | Type | Linked to the user | Used for tracking | Purpose |
| --- | --- | --- | --- | --- |
| Diagnostics | Crash Data | Yes | No | App Functionality |
| Diagnostics | Performance Data | Yes | No | App Functionality |
| Diagnostics | Other Diagnostic Data | Yes | No | App Functionality |

This covers support bundles that users email to support and that support keeps. Crash Data and Performance Data come from the MetricKit reports in the bundle (crash and hang call stacks, CPU, memory, launch, and responsiveness metrics). Other Diagnostic Data covers the rest of the bundle. Decided by Eric on 2026-12-03, keeping MetricKit reports in the bundle. Everything else stays uncollected:

- Health data, credentials, tokens, and pump records go only to Tandem. Tandem is the user's own account provider, not a third-party partner whose code is in the app. PumpSync's developer cannot access the data.
- Everything else PumpSync stores stays on the device.
- MetricKit data is generated by Apple and stays on the device unless the user includes it in a support bundle.

The label will read **Data Linked to You: Diagnostics**.

### Judgment calls to confirm before submitting

1. **Tandem as recipient.** Apple's definition covers the developer and "third-party partners." Sending data to a service the user signs in to, at the user's request, is not covered by either. The 2026-08 worksheet already disclosed the developer's own service only, not Tandem. If Apple ever questions this, the factual answer is in the table above.
2. **Support bundles: declared.** The app never sends a bundle itself. The user exports a redacted text file through the share sheet and may email it to support, where it is kept. Apple's optional-disclosure exemption for customer-service data applies only if every condition holds. One condition is that the user's name or account name is prominently displayed in the submission form, and a share-sheet export to Mail does not meet it. So the bundle is declared as **Crash Data**, **Performance Data**, and **Other Diagnostic Data**, linked to the user through their email address. A bundle holds app and iOS versions, device model, sync timestamps, counts, initial range, redacted error text, the app event log, and up to 50 MetricKit reports with crash and hang call stacks and performance metrics. It holds no credentials, tokens, or pump records. If a bundle format change adds health values, reassess whether **Health & Fitness → Health** must also be declared.
3. **Support email address.** The user's email address reaches support through their own mail app, not through PumpSync. It is not declared separately. Revisit this if the app ever adds an in-app contact form.
4. **Tracking.** No. No data is linked with third-party data or shared with a data broker.

### Replace the published label

As of the 2026-11-05 status record, the published App Store Connect label declares **User ID**, **Device ID**, and **Purchase History**, linked to identity, for App Functionality. That described the retired hosted service, App Attest, and subscription. It is wrong for the direct client. Before external TestFlight review or App Store submission, remove those three entries and declare only the three Diagnostics types described above. Changing the label is Eric's action in App Store Connect; this file does not change it.

## Privacy manifest gap

The app target has no `PrivacyInfo.xcprivacy`. The app calls `UserDefaults`, which Apple lists as a required-reason API, so App Store Connect can flag the upload (ITMS-91053) or reject it. Before submission, add a manifest that declares:

- `NSPrivacyTracking`: `false`
- `NSPrivacyTrackingDomains`: empty
- `NSPrivacyCollectedDataTypes`: three entries, `NSPrivacyCollectedDataTypeCrashData`, `NSPrivacyCollectedDataTypePerformanceData`, and `NSPrivacyCollectedDataTypeOtherDiagnosticData`, each with `NSPrivacyCollectedDataTypeLinked` `true`, `NSPrivacyCollectedDataTypeTracking` `false`, and purpose `NSPrivacyCollectedDataTypePurposeAppFunctionality`, matching the label
- `NSPrivacyAccessedAPITypes`: `NSPrivacyAccessedAPICategoryUserDefaults` with reason `CA92.1` (data accessible only to the app itself)

Re-check Apple's required-reason API list for file timestamp, system boot time, and disk space APIs at that time. The current source has no calls to those APIs. Adding the manifest is a source change and is tracked separately from this document.

## Privacy links

- Privacy Policy URL (required): `https://pumpsync.ericslutz.dev/privacy/`. The in-app **Data handling** screen links to it via `AppConstants.privacyPolicyURL`.
- Privacy Choices URL (optional): `https://pumpsync.ericslutz.dev/privacy/data-deletion/`. The page explains how to remove Tandem credentials in the app, manage Health permissions, and delete local data by deleting the app.
- Terms of Use: `https://pumpsync.ericslutz.dev/terms/`. With no subscription, guideline 3.1.2 no longer requires a terms link in the app or the description. Apple's standard EULA applies unless a custom license is set under App Information. `AppConstants.termsOfUseURL` is currently unused.

### Account deletion

PumpSync has no PumpSync account. The only sign-in is the user's existing Tandem account, which PumpSync does not create. Guideline 5.1.1(v) requires in-app deletion for accounts an app lets users create, so it should not apply. **Settings → Tandem Account → Remove Account** deletes the saved credentials from the device. The earlier question about an installation-bound hosted identity no longer applies because that identity was retired.

## HealthKit submission wording

Use this wording in App Review notes and public support material:

> PumpSync signs in to the user's own Tandem Source account directly from the device, using credentials kept in the device-only Keychain. With the user's permission, it writes Tandem insulin and carbohydrate samples to Apple Health. PumpSync has no server: pump records are processed on the device and are not sent to the developer. PumpSync does not read HealthKit data. It does not use HealthKit data for advertising, marketing, tracking, or data mining. It does not provide medical advice, diagnosis, treatment, or dosing recommendations.

## Checklist before submission

- [ ] App Store Connect App Privacy declares only Diagnostics → Crash Data, Performance Data, and Other Diagnostic Data (each linked, App Functionality, no tracking), and the former User ID, Device ID, and Purchase History entries are removed.
- [ ] The website Privacy Policy says that support keeps support bundles users choose to email, and for how long.
- [ ] `PrivacyInfo.xcprivacy` is in the app target and the uploaded build has no ITMS-91053 warning.
- [ ] The build's only outbound hosts are the Tandem hosts listed above. Re-run the URL grep in `PumpSync/Sources` if networking changed.
- [ ] No third-party SDK, analytics, or crash-reporting dependency has been added.
- [ ] The Privacy Policy and Account and Data Deletion pages are publicly reachable and match this file.
- [ ] HealthKit purpose strings (`NSHealthUpdateUsageDescription`, `NSHealthShareUsageDescription`) match actual use. The share string says the app checks authorization status. Confirm that wording with App Review if they question a read string on a write-only app.
- [ ] Tandem disclosure wording matches the latest review of Tandem's terms.
- [ ] Physical-device acceptance in [`../app-store/direct-beta.md`](../app-store/direct-beta.md) is recorded for the candidate build.

## History

- 2026-12-03: Support bundles emailed to support are declared as Crash Data, Performance Data, and Other Diagnostic Data, per Eric's decision after review.
- 2026-12-03: Rewritten for the direct Tandem client. Removed the hosted service, App Attest, subscription, and Sample Preview answers, which applied only to builds before 2026-11-21. Those answers are in git history.
- 2026-08-15: First version, for service-backed builds.
