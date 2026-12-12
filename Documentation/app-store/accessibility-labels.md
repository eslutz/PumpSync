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
- **Tandem account:** check the connection status and open Manage connection. Update the saved password or sign in again for the saved account, switch accounts, or disconnect through a system alert. On sign-in forms, enter credentials and toggle password visibility. PumpSync detects the region for new accounts.
- **Apple Health access:** review which data types PumpSync may write, follow the instructions to change them, and use **Open Health app**.
- **Insulin concentration:** choose the pump's concentration and read how conversion works.
- **Sync:** choose the initial import range, understand what blocks syncing, start **Sync now**, follow progress, and read the result, including recovery actions such as **Try again** or reconnecting.
- **Sync history:** review recent syncs, open **Sync details**, and change **Show history for** between 7, 14 and 30 days.
- **Source data:** open **Inspect source data**, load and refresh records, cancel a refresh, and read record details.
- **Support and diagnostics:** open the diagnostics log and an event, share an entry or the support bundle, and read **Data and privacy** and **How PumpSync works**.

## Manual validation

Use current iOS and iPadOS simulators, and repeat on a physical iPhone before release. For simulator checks, follow the [local simulator selection policy](../../AGENTS.md#local-simulator-selection).

- **VoiceOver:** complete the task matrix with spoken VoiceOver on a physical iPhone. Confirm reading order, labels, values, hints, selected states and actions make sense, and that sync progress and results are announced.
- **Voice Control:** complete the task matrix by voice only. Use visible control names where possible and "Show numbers" for forms.
- **Larger Text:** test standard, large and the largest accessibility text sizes. Text wraps, rows grow, and every control, including the last row on each screen, stays reachable.
- **Dark Interface:** test light and dark appearance. All text and controls stay legible.
- **Differentiate Without Color Alone:** use grayscale or a color filter. Sync states and errors read through text and icon shape, not color.
- **Sufficient Contrast:** turn on Increase Contrast, Bold Text and Reduce Transparency. Secondary text, disabled states and the status card stay readable.
- **Reduced Motion:** turn on Reduce Motion. No task depends on animation, and progress stays clear without continuous motion.

## Automated coverage

The UI tests (run locally with `Scripts/ios/run-full-tests.sh`) cover:

- VoiceOver labels, focus and navigation for sync states, settings destinations, concentration selection, diagnostics and source data.
- Xcode accessibility audits of the core screens and the Tandem account screen.
- Layout, typography and reachability at the standard and largest accessibility text sizes on iPhone SE.
- Dark appearance on core screens, and iPad screen coverage.
- Unique accessible names for diagnostics actions, and concentration choices with native selection and adequate targets.

These tests are a guardrail. They do not replace the manual validation above.
