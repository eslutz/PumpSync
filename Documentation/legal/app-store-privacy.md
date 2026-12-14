# App Store Privacy Answers

The data inventory describes the current source. The App Store Connect answers below were last confirmed on 2026-12-03 against `9524ce7` (version 1.0.0, build setting 37). Recheck the answers for the submitted build.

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
| Tandem username and password | Device-only Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`). Sent over HTTPS only to Tandem. Setup tries the other region only after a rejected sign-in. Later syncs use the region that accepted the sign-in. | Until the user disconnects. On first launch after reinstall, PumpSync removes any remaining Keychain items for this app before reading them. | `Storage/SecureKeychainStore.swift`, `Tandem/TandemCredentialStore.swift` |
| Tandem access token and pumper ID | Memory only, for one sign-in and report session. Redirects are never followed with credentials or tokens. | Released when the attempt ends. | `Tandem/DirectTandemDataSource.swift` |
| Raw pump events and converted samples | Downloaded from Tandem into memory. Permitted samples are written to HealthKit. Source inspection shows records without writing or saving them. | Not persisted by PumpSync. Apple Health keeps written samples. | `Sync/SyncCoordinator.swift`, `Health/HealthKitService.swift`, `Health/PreparedHealthSamples.swift` |
| Import ledger | `UserDefaults` holds HMAC-SHA256 hashes of Tandem record IDs and import times. New imports also store keyed tags for the pump assignment, type, event identity, reported amount, unit and duration. The HMAC key is a device-only Keychain item. The ledger contains no raw pump IDs, record IDs, amounts or durations. | Disconnecting preserves the hashes. On each nonempty write, PumpSync drops entries older than 370 days and trims older hashes toward 5,000 entries. Hashes from the last 14 days can temporarily exceed that target. | `Storage/ImportedSampleLedger.swift` |
| Concentration and account review flag | AES-GCM encrypted preferences, with a separate device-only Keychain key. | The same account keeps the setting. Disconnecting or switching accounts resets it. | `Storage/ProtectedAppRecords.swift`, `Health/InsulinConcentrationStore.swift` |
| Sync metadata, attempt history, app event log | Separately authenticated, encrypted preferences for the local owner and history scope, timestamps, counts, error text, sync window and initial range. Logs and exports filter account-specific events. | Up to 30 days of attempts and 200 app events. The current account’s cursor and last result persist beyond the timeline. | `Storage/ProtectedAppRecords.swift`, `Storage/SyncMetadataStore.swift`, `Sync/SyncAttemptStore.swift`, `App/DiagnosticsLogStore.swift` |
| MetricKit reports | Up to 50 filtered reports in Application Support with device file protection and backup exclusion. | On device. | `App/MetricKitDiagnosticsCollector.swift`, `App/NativeDiagnosticsStore.swift`, `App/NativeDiagnosticsArchive.swift` |
| Support bundle | The iOS share sheet requests a redacted text file for **Share support bundle** or the selected log for **Share all**. Sync dates, counts and errors can be included. The user chooses the destination. | Outside PumpSync's control once shared. | `App/SupportBundleBuilder.swift`, `UI/DeveloperView.swift` |

The app requests write permission for insulin and carbohydrate samples. It requests no HealthKit read types.

New samples retain the existing event-derived external ID, sync identifier and sync version. Insulin samples also include HealthKit’s delivery reason. PumpSync uses the assignment, event list and original report fields locally. It does not attach these as extra metadata to new samples. Earlier samples may still include them. Updating PumpSync does not change records already in Health.

Device backups can include [preferences](https://developer.apple.com/documentation/foundation/userdefaults). The encryption and duplicate-check keys use [device-only accessibility](https://developer.apple.com/documentation/security/ksecattraccessibleafterfirstunlockthisdeviceonly) for background refresh after the first unlock. Those keys do not migrate to a different device. PumpSync never replaces a missing key when protected records are present. See [Connection recovery](../connection-recovery.md).

The app uses Apple CryptoKit and Security for local encryption, authentication codes and key storage. Apple lists [encryption provided by the operating system](https://developer.apple.com/help/app-store-connect/reference/app-information/export-compliance-documentation-for-encryption) as requiring no encryption documentation in App Store Connect. Reassess the export answers if the app adds a separate cryptographic implementation or library.

PumpSync sends sign-in and report requests only to Tandem. The regional flows use these hosts.

- US: `tdcservices.tandemdiabetes.com`, `source.tandemdiabetes.com`, `sso.tandemdiabetes.com`
- EU: `tdcservices.eu.tandemdiabetes.com`, `source.eu.tandemdiabetes.com`

Choosing a support, privacy or password recovery link opens the browser. These links contain no sign-in details, diagnostics or pump records.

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

- The app sends credentials and tokens only to Tandem, the user's account provider. Pump records flow from Tandem to the device. PumpSync writes the permitted samples to Apple Health and never reads Health data. It sends none of these records or credentials to the developer.
- PumpSync does not upload local preferences to the developer. System backups can include the stored preferences described above.
- PumpSync stores Apple’s MetricKit reports locally. A user can copy or share reports separately or include them in a support bundle.

The label will read **Data Linked to You: Diagnostics**.

### Judgment calls to confirm before submitting

1. **Tandem as recipient.** Apple's definition covers the developer and "third-party partners." Sending data to a service the user signs in to, at the user's request, is not covered by either. The 2026-08 worksheet already disclosed the developer's own service only, not Tandem. If Apple ever questions this, the factual answer is in the table above.
2. **Support bundles: declared.** The app never sends a bundle itself. The user exports a redacted text file through the share sheet and may email it to support. Support keeps the email and bundle while the conversation is open and deletes them once it ends, which is still longer than real-time servicing. Apple's optional-disclosure exemption for customer-service data applies only if every condition holds. One condition is that the user's name or account name is prominently displayed in the submission form, and a share-sheet export to Mail does not meet it. So the bundle is declared as **Crash Data**, **Performance Data**, and **Other Diagnostic Data**, linked to the user through their email address. A bundle holds app and iOS versions, device model, sync timestamps, counts, initial range, redacted error text, the app event log, and up to 50 MetricKit reports with crash and hang call stacks and performance metrics. It holds no credentials, tokens, or pump records. If a bundle format change adds health values, reassess whether **Health & Fitness → Health** must also be declared.
3. **Support email address.** The user's email address reaches support through their own mail app, not through PumpSync. It is not declared separately. Revisit this if the app ever adds an in-app contact form.
4. **Tracking.** No. No data is linked with third-party data or shared with a data broker.

### Replace the published label

On 2026-12-03, Eric confirmed the App Store Connect label declares only the three Diagnostics types above. The hosted-era **User ID**, **Device ID**, and **Purchase History** entries are unchecked.

## Privacy manifest

`PumpSync/Resources/PrivacyInfo.xcprivacy` is in the app target's Resources build phase. It declares:

- `NSPrivacyTracking`: `false`
- `NSPrivacyTrackingDomains`: empty
- `NSPrivacyCollectedDataTypes`: `NSPrivacyCollectedDataTypeCrashData`, `NSPrivacyCollectedDataTypePerformanceData`, and `NSPrivacyCollectedDataTypeOtherDiagnosticData`, each linked, not used for tracking, with purpose `NSPrivacyCollectedDataTypePurposeAppFunctionality`, matching the label
- `NSPrivacyAccessedAPITypes`: `NSPrivacyAccessedAPICategoryUserDefaults` with reason `CA92.1` (data accessible only to the app itself)

The source makes no calls to the other required-reason API categories (file timestamp, system boot time, disk space, active keyboards) in the reviewed application sources. Update the manifest if any of those, or new collected data, are added.

## Privacy links

- Privacy Policy URL (required): `https://pumpsync.ericslutz.dev/privacy/`. The in-app **Settings → Data and privacy** screen links to it via `AppConstants.privacyPolicyURL`.
- Privacy Choices URL (optional): `https://pumpsync.ericslutz.dev/privacy/data-deletion/`. The page explains how to remove Tandem credentials in the app, manage Health permissions, and delete local data by deleting the app.
- Terms of Use: `https://pumpsync.ericslutz.dev/terms/`. With no subscription, guideline 3.1.2 no longer requires a terms link in the app or the description. Apple's standard EULA applies unless a custom license is set under App Information. `AppConstants.termsOfUseURL` is currently unused.

### Account deletion

PumpSync has no PumpSync account. The only sign-in is the user's existing Tandem account, which PumpSync does not create. Guideline 5.1.1(v) requires in-app deletion for accounts an app lets users create, so it should not apply. In **Settings → Tandem account → Manage connection**, choose **Disconnect Tandem** and confirm **Disconnect**. This removes the saved credentials on that device. It leaves previously imported Apple Health records and the local duplicate history in place.

## HealthKit submission wording

Use this wording in App Review notes and public support material:

> PumpSync signs in to the user's own Tandem Source account directly from the device, using credentials kept in the device-only Keychain. With the user's permission, it writes Tandem insulin and carbohydrate samples to Apple Health. PumpSync has no server: pump records are processed on the device and are not sent to the developer. PumpSync does not read HealthKit data. It does not use HealthKit data for advertising, marketing, tracking, or data mining. It does not provide medical advice, diagnosis, treatment, or dosing recommendations.

## Checklist before submission

- [ ] App Store Connect App Privacy declares only Diagnostics → Crash Data, Performance Data, and Other Diagnostic Data (each linked, App Functionality, no tracking), and the former User ID, Device ID, and Purchase History entries are removed.
- [ ] The website Privacy Policy says that support keeps emailed support bundles only until the conversation ends.
- [ ] `PrivacyInfo.xcprivacy` matches the label and the source, and the uploaded build has no ITMS-91053 warning.
- [ ] Only the listed Tandem hosts receive sign-in and report requests. Re-run the URL grep in `PumpSync/Sources` if networking changed.
- [ ] Confirm the [encryption declaration](https://developer.apple.com/documentation/bundleresources/information-property-list/itsappusesnonexemptencryption) against the submitted binary and its dependencies.
- [ ] No third-party SDK, analytics, or crash-reporting dependency has been added.
- [ ] The Privacy Policy and Account and Data Deletion pages are publicly reachable and match this file.
- [ ] HealthKit purpose strings (`NSHealthUpdateUsageDescription`, `NSHealthShareUsageDescription`) match actual use. The share string says the app checks authorization status. Confirm that wording with App Review if they question a read string on a write-only app.
- [ ] Tandem disclosure wording matches the latest review of Tandem's terms.
- [ ] Physical-device acceptance in [`../app-store/beta-acceptance.md`](../app-store/beta-acceptance.md) is recorded for the candidate build.

## History

- 2026-12-09: Removed the note on former service URLs and upgrade cleanup. The app no longer contains either.
- 2026-12-03: Support bundles emailed to support are declared as Crash Data, Performance Data, and Other Diagnostic Data, per Eric's decision after review.
- 2026-12-03: Rewritten for the direct Tandem client. Removed the hosted service, App Attest, subscription, and Sample Preview answers, which applied only to builds before 2026-11-21. Those answers are in git history.
- 2026-08-15: First version, for service-backed builds.
