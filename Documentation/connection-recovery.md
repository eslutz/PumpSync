# Connection recovery and sync feedback

PumpSync connects directly to the Tandem region that accepted the saved sign-in. After setup, **Sync now** stays near the top of Sync. The **History** menu on Sync and **Show history for** in Settings share a filter for the past 7, 14, or 30 days. Open a run to see its trigger, time, retrieval window and available counts in **Sync details**.

## Recovering an import

- For a rejected sign-in, choose **Reconnect to Tandem**. If the saved sign-in cannot be read, check again after unlocking the device. PumpSync requires confirmation before it removes an unreadable sign-in.
- **Review Apple Health access** shows the write permissions for insulin and carbohydrates. If Health is unavailable, use **Check again**. If a permission is off, change it in Health. With at least one enabled permission, **Sync now** imports the allowed types. A later sync can pick up skipped records still available from Tandem.
- If PumpSync cannot read the saved concentration, sync and source inspection pause. Use **Choose insulin concentration** on Sync or open **Settings → Insulin concentration**. Select the concentration in your pump. Your sync history and previously saved records stay in place.
- If a previous concentration has no recorded account owner, setup asks you to choose again. No option is preselected. Closing and reopening the app keeps the request in place.
- To retry a failed first import, tap **Start first import**. After setup, use **Sync now**. When Tandem asks the app to wait, the sync action stays unavailable until the indicated time.
- A newer failure or interruption can appear alongside the last successful time. A gap before the available history window appears in the import result. Previously imported records and missing permissions can reduce the number of samples saved.
- If PumpSync cannot verify the local duplicate history, it stops before submitting new samples. Preserve the installation and contact support.

Manual, app-open and background sync share an in-flight operation. The first import requires an explicit start and captures the selected range and concentration. Automatic checks start after the first successful import. A rejected sign-in, a disconnected account or an unreadable concentration stops new refresh requests. A temporary Keychain lockout preserves the schedule, but a refresh still needs a validated account to run. Foreground or background work continues while it has a valid execution lease. PumpSync checks cancellation before submitting Health writes and before recording success. It records confirmed writes for deduplication even if an attempt is subsequently abandoned.

## Inspecting source records

Confirm your insulin concentration in setup, then open **Settings → Support and diagnostics → Inspect source data** to view a read-only preview. You can inspect records before starting the first import. Inspection shows available records, the effective time range, and converted values. A preview can include records already imported to Apple Health. Inspecting or refreshing the list leaves Health samples and the sync watermark untouched.

The app event log, its copy and share actions, and the support bundle show sync activity for the current account. Changing accounts hides previous sync events. **Log actions → Clear app events** removes retained events for every account on the device. Device performance reports have a separate clear action.

For local validation, use synthetic data when checking account changes, permission failures, preview cancellation, and recovery. Physical-device checks for direct-account imports and actual Apple Health writes are described in the [beta acceptance checklist](app-store/beta-acceptance.md).
