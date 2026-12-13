# Connection recovery and sync feedback

PumpSync connects directly to the Tandem region that accepted the saved sign-in. After setup, **Sync now** stays near the top of Sync. The **History** menu on Sync and **Show history for** in Settings share a filter for the past 7, 14, or 30 days. Open a run to see its trigger, time, retrieval window and available counts in **Sync details**.

## Recovering an import

- If **Saved data unavailable** appears, unlock the device and tap **Check again**. If the problem persists, keep the app installed and open **PumpSync support**. Mention a recent device restore. Do not send passwords, pump records or protected files.
- For a rejected sign-in, choose **Reconnect to Tandem**. If the saved sign-in cannot be read, check again after unlocking the device. PumpSync requires confirmation before it removes an unreadable sign-in.
- During setup, the Apple Health heading explains whether a request failed, access is off or Health is unavailable. If a request fails, tap **Continue** to retry. If access is off, tap **Open Health app**, follow the steps and return to PumpSync. If Health is unavailable, use **Check again**. VoiceOver announces when the status remains unchanged.
- **Review Apple Health access** shows the write permissions for insulin and carbohydrates. Either permission is sufficient. The first import still requires **Start first import**. Afterward, **Sync now** imports the allowed types. A later sync can pick up skipped records still available from Tandem.
- A new setup can suggest U-100. Settings shows **Not set** until there is a saved choice. Choosing the value on a connected account in Settings also confirms it. The first import still waits for **Start first import**.
- If the saved concentration is unreadable or missing after an earlier successful sync, imports and source inspection pause. Use **Choose insulin concentration** on Sync or open **Settings → Insulin concentration**. Select the concentration in your pump. Your sync history and previously saved records stay in place.
- If a previous concentration has no recorded account owner, setup asks you to choose again. No option is preselected. Closing and reopening the app keeps the request in place.
- To retry a failed first import, tap **Start first import**. After setup, use **Sync now**. When Tandem asks the app to wait, the sync action stays unavailable until the indicated time.
- A newer failure or interruption can appear alongside the last successful time. A gap before the available history window appears in the import result. Previously imported records and missing permissions can reduce the number of samples saved.
- If PumpSync cannot verify the local duplicate history, it stops before submitting new samples. Preserve the installation and contact support. A different pump assignment, record type, reported amount or duration for the same record also stops the batch. New basal entries use the original pump event to recognize an unchanged interval after the device changes time zone. Older hashes can still identify an exact repeat. They cannot reliably detect a time shift or a corrected amount.

## Leaving the app

If the most recent pump activity lacks an assignment ID or ties with another pump, check the latest upload in Tandem Source. PumpSync stops before downloading logs for an older pump. A valid upload time can resolve a missing or invalid event date. When activity on another pump has no readable date, PumpSync cannot determine which pump is current. An unidentified entry that is clearly older does not prevent the current download.

The app covers its content while the scene is inactive or in the background. If you leave a concentration confirmation, the prompt closes and the previous choice stays in effect. Open the setting again to make the change. Entering the background also clears an unsaved password. Brief interruptions such as Password AutoFill hide a revealed password without discarding the entry.

## Protected storage

At launch the app registers its background handler synchronously. The first foreground or background request prepares storage off the main actor. Concurrent requests share that work. PumpSync checks the install marker before opening its device-only Keychain items. A missing marker while locked defers the check. If the marker is missing and saved settings, history or a duplicate ledger remain, PumpSync pauses and preserves the Keychain. Only a fresh installation without those records can clear leftover Keychain items during startup.

The app verifies every protected field and prepares all pending changes before it writes new copies. Once the encrypted values are in place, it removes the original sync metadata before the concentration, so an older reader loses the previous success first. If interrupted, migration resumes with the remaining fields. When both copies of a field exist during migration, they must agree. A mismatch pauses the upgrade and leaves every field intact.

Protected records use separate keys. Opening an older version can create an empty cursor and startup log. Those defaults cannot overwrite the protected records and are discarded on return. A conflicting concentration or sync from an older version pauses access and preserves both copies. A missing key or failed authentication also blocks access.

## Sync lifecycle

Manual, app-open and background sync share an in-flight operation. The first import requires an explicit start and captures the selected range and concentration. Automatic checks start after the first successful import. A rejected sign-in, a disconnected account or an unreadable concentration stops new refresh requests. A temporary Keychain lockout preserves the schedule, but a refresh still needs a validated account to run. Foreground or background work continues while it has a valid execution lease. PumpSync checks cancellation before submitting Health writes and before recording success. It records confirmed writes for deduplication even if an attempt is subsequently abandoned.

## Inspecting source records

Confirm your insulin concentration in setup or Settings, then open **Settings → Support and diagnostics → Inspect source data** to view a read-only preview. To inspect records before granting Apple Health access, connect Tandem, then choose the concentration in **Settings → Insulin concentration**. Starting the first import still requires write access and a tap on **Start first import**. Inspection shows available records, the effective time range, and converted values. A preview can include records already imported to Apple Health. Inspecting or refreshing the list leaves Health samples and the sync watermark untouched.

The app event log, its copy and share actions, and the support bundle show sync activity for the current account. Changing accounts hides previous sync events. In the app event log, **Log actions → Clear all** removes retained events for every account on the device. Device performance reports have a separate clear action.

PumpSync prepares redacted details in the background and checks that the selected entries are still available before copying or sharing. Changing accounts or clearing a log can cancel a pending export. Confirming a clear immediately hides performance reports while the device updates storage. The support bundle omits hidden or unavailable reports. If the clear cannot be saved, the device keeps the previous reports. Once storage recovers, use **Clear all** again to remove them. Clearing a log does not remove copies that have already reached the clipboard or a share destination.

For local validation, use synthetic data when checking account changes, permission failures, preview cancellation, and recovery. Physical-device checks for direct-account imports and actual Apple Health writes are described in the [beta acceptance checklist](app-store/beta-acceptance.md).
