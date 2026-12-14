# App Store Accessibility Labels

PumpSync claims these accessibility labels in App Store Connect for iPhone and iPad:

- VoiceOver
- Voice Control
- Larger Text
- Dark Interface
- Differentiate Without Color Alone
- Sufficient Contrast
- Reduced Motion

Every common task below must work with each claimed feature. Recheck them with the manual validation before each release.

## Common task matrix

Validate each claimed feature against these tasks in the iPhone tab bar layout and the iPad sidebar layout:

- **Launch and status:** open the app, understand whether a Tandem account is connected, whether Apple Health access is granted, and the last sync result. Switch between **Sync** and **Settings**.
- **Saved settings and sign-in recovery** — Confirm VoiceOver reads the heading, explanation and actions in order. At the largest text size, reach **Check again** and **PumpSync support**. For an unreadable sign-in, verify that removing it requires confirmation and that **Cancel** keeps it.
- **Tandem account** — Check connection status and open **Manage connection**. Update the password or sign in again for the saved account. Switch accounts and check automatic region detection. Cancel the disconnect alert before confirming a disconnect.
- **Password entry** — With test credentials, check that VoiceOver reads the saved address once before the secure field, **Show password**, the Keychain note and **Save**. Reveal the draft while typing. Clear it and confirm the next entry is masked. Switch apps with the draft visible, then return. Check that the field is secure and empty, **Save** is disabled and the saved address is unchanged.
- **Apple Health access:** review which data types PumpSync may write, follow the instructions to change them, and use **Open Health app**.
- **Insulin concentration** — Before saving a choice, check that Settings shows **Not set**. Choose the pump’s concentration and confirm that the selected row stays in view. Read how conversion works.
- **Sync** — Choose a history range and tap **Start first import**. For later checks, use **Sync now**. Follow progress, read the result and confirm that VoiceOver announces the same outcome. Check the instructions for reconnecting, changing Health access and waiting for a retry.
- **Sync history** — Review recent syncs and open **Sync details**. Change **Show history for** between 7, 14 and 30 days. Confirm you can reach earlier attempts after a week with no new records.
- **Source data:** open **Inspect source data**, load and refresh records, cancel a refresh, and read record details.
- **Support and diagnostics** — Open an event and a performance report. Share a test entry or a synthetic support bundle. In the clear alert, check that you can read what will be removed and reach both **Clear** and **Cancel**. Check the reading order of the empty log. Read **Data and privacy** and **How PumpSync works**.

## Manual validation

Use current iOS and iPadOS simulators, and repeat on a physical iPhone before release. For simulator checks, follow the [local simulator selection policy](../../AGENTS.md#local-simulator-selection).

- **VoiceOver:** complete the task matrix with spoken VoiceOver on a physical iPhone. Confirm reading order, labels, values, hints, selected states and actions make sense, and that sync progress and results are announced. On a test installation with synthetic data, use VoiceOver to propose another concentration, cancel and verify that the previous selection is unchanged. Confirm the change and check that the spoken selection agrees with the checkmark. On a physical iPhone Duo, use VoiceOver to select **Past 7 days** on the cover and inner displays. Confirm the checkmark and spoken selection before starting the first import. Repeat after rotating and partially folding the phone.
- **Voice Control:** complete the task matrix by voice only. Use visible control names where possible and "Show numbers" for forms.
- **Larger Text:** test standard, large and the largest accessibility text sizes. Text wraps, rows grow, and every control, including the last row on each screen, stays reachable.
- **Dark Interface:** test light and dark appearance. All text and controls stay legible.
- **Differentiate Without Color Alone:** use grayscale or a color filter. Sync states and errors read through text and icon shape, not color.
- **Sufficient Contrast:** turn on Increase Contrast, Bold Text and Reduce Transparency. Secondary text, disabled states and the status card stay readable.
- **Reduced Motion:** turn on Reduce Motion. No task depends on animation, and progress stays clear without continuous motion.

## Automated coverage

Run `bash Scripts/ios/run-full-tests.sh` for the full suite on iPhone SE. Run the iPad layout and split view tests separately on an iPad. The [XCTest VoiceOver service](https://developer.apple.com/documentation/xcuiautomation/xcuivoiceoverservice) requires iOS or iPadOS 27 or later. Its tests report a skip on 26. Use the accessibility audits there and verify spoken interactions manually.

The UI tests cover these tasks.

- VoiceOver labels, focus and navigation for sync states, recovery, saved and new account forms, settings destinations, concentration selection, diagnostics and source data.
- Keyboard focus, masking, background clearing and cancellation of a synthetic password draft. A saved password never appears in the edit form.
- Xcode accessibility audits of core screens, saved settings and sign-in recovery, the Tandem account, performance details and empty logs.
- Layout, typography and reachability at the standard and largest accessibility text sizes on iPhone SE.
- Dark appearance on core screens, and iPad screen coverage.
- Unique accessible names for diagnostics actions, and concentration choices with native selection and adequate targets.

Set `device_id` to the UDID of the booted simulator. Run `bash Scripts/ios/validate-design-accessibility.sh "$device_id"` to test all 12 Dynamic Type sizes. The three tests check the sign-in fields and regional disclosure, account controls, conversion help, history range and results, Health action, privacy link, version footer and diagnostics. They scroll to the final line and measure the text against the current system fonts. The sign-in test also measures the rendered contrast of the disabled Connect button and the visible sign-in note. The script checks the UIKit category reported by each test at each size and restores the previous setting.

Complete the manual checks above before confirming the App Store labels.
