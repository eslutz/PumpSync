# App Store Listing Screenshots

The direct Tandem app produces ten screenshots per captured display and orientation using isolated fixture data.

## Uploaded set

Only the 30 screenshots uploaded to App Store Connect are kept here, ten per device type, in upload order:

- **iPhone (Dynamic Island, medium display):** all ten `iphone-dynamic-island-medium-…` screenshots.
- **iPad 13-inch:** all ten landscape `ipad-pro-13-landscape-…` screenshots. Portrait isn't uploaded.
- **iPhone Duo:** one set of ten from all three displays: two on the closed screen, five open in landscape, two open in portrait, and one closed to finish. Upload them in this order; slots 8 and 9 are intentionally out of file-number order.

  | Slot | Display | File |
  | --- | --- | --- |
  | 1 | Closed | `iphone-duo-outer-app-store-listing-00-connect-tandem.png` |
  | 2 | Closed | `iphone-duo-outer-app-store-listing-01-status-overview.png` |
  | 3 | Open, landscape | `iphone-duo-inner-landscape-app-store-listing-02-sync-workflow.png` |
  | 4 | Open, landscape | `iphone-duo-inner-landscape-app-store-listing-02a-sync-result-details.png` |
  | 5 | Open, landscape | `iphone-duo-inner-landscape-app-store-listing-03-settings-pumpsync.png` |
  | 6 | Open, landscape | `iphone-duo-inner-landscape-app-store-listing-06-tandem-account.png` |
  | 7 | Open, landscape | `iphone-duo-inner-landscape-app-store-listing-07-apple-health.png` |
  | 8 | Open, portrait | `iphone-duo-inner-app-store-listing-09-developer.png` |
  | 9 | Open, portrait | `iphone-duo-inner-app-store-listing-08-data-handling.png` |
  | 10 | Closed | `iphone-duo-outer-app-store-listing-10-source-data.png` |

The capture scripts still write every screenshot for the display they run on. After a capture, keep only the files above and delete the rest.

Set `SCREENSHOT_SET=additional` on any capture command to export just the three supplementary screenshots, keeping the rest of the selected set in place:

- `00-connect-tandem.png` shows the Connect Tandem step of first-launch setup.
- `02a-sync-result-details.png` shows records received and saved from a successful sync.
- `10-source-data.png` shows the source-data inspector populated with fixture records.

All three scripts find their simulator the same way, through `Scripts/ios/select-listing-simulator.sh`. Set `SIMULATOR_UDID` to use a specific simulator. Otherwise the helper picks the newest installed iOS runtime that supports the device, reuses a simulator of that device and runtime (the stock name first, then a renamed one), and creates one with the stock name only when no eligible match exists. The dedicated multitasking preview iPad requires an explicit `SIMULATOR_UDID`. The helper boots the simulator. The capture script uses light appearance and sets the clock to 9:41 unless the simulator already has custom status bar overrides. It restores the previous appearance and any iPad windowing changes on exit.

Each run writes its result bundle and attachments to a new temporary directory. To choose paths on iPhone or iPad, set `RESULT_BUNDLE` to an unused path and `ATTACHMENTS_DIR` to an empty or new directory. On Duo, `WORK_DIR` holds separate run directories and reusable build data. Set `OUTPUT_DIR` to a separate folder to review captures without changing the listing assets.

The landscape iPad and open Duo runs use a temporary capture helper on the Mac’s loopback interface to get the full display size. Each run passes the test runner a new private URL and closes the helper when the test command exits. Keep result bundles local. Use a simulator without personal information or notifications because these captures include the entire display.

The iPhone screenshots for App Store Connect's iPhone with Dynamic Island (medium display) group, named `iphone-dynamic-island-medium-…`, are captured from the iPhone 18 Pro simulator at its native `1206 × 2622` resolution.

```sh
Scripts/ios/capture-iphone-app-store-screenshots.sh
```

- `iphone-dynamic-island-medium-app-store-listing-01-status-overview.png`: App Store listing screenshot for the initial Sync screen.
- `iphone-dynamic-island-medium-app-store-listing-02-sync-workflow.png`: App Store listing screenshot for the Sync tab workflow.
- `iphone-dynamic-island-medium-app-store-listing-03-settings-pumpsync.png`: App Store listing screenshot for account, Apple Health and import settings.
- `iphone-dynamic-island-medium-app-store-listing-06-tandem-account.png`: App Store listing screenshot for Tandem account setup.
- `iphone-dynamic-island-medium-app-store-listing-07-apple-health.png`: App Store listing screenshot for Apple Health access.
- `iphone-dynamic-island-medium-app-store-listing-08-data-handling.png`: App Store listing screenshot for data handling.
- `iphone-dynamic-island-medium-app-store-listing-09-developer.png`: App Store listing screenshot for diagnostics and support export.

The iPad screenshots are captured from the iPad Pro 13-inch simulator using the screenshot UI-test fixture. The script temporarily selects **Full Screen Apps** and reboots the simulator if the setting changes. The default captures portrait at `2064 × 2752`. The landscape run captures `2752 × 2064` and adds `-landscape` to the filename prefix.

```sh
Scripts/ios/capture-ipad-app-store-screenshots.sh
SCREENSHOT_ORIENTATION=landscape Scripts/ios/capture-ipad-app-store-screenshots.sh
```

- `ipad-pro-13-app-store-listing-01-status-overview.png`: App Store listing screenshot for the initial Sync screen on iPad.
- `ipad-pro-13-app-store-listing-02-sync-workflow.png`: App Store listing screenshot for the Sync workflow.
- `ipad-pro-13-app-store-listing-03-settings-pumpsync.png`: App Store listing screenshot for account, Apple Health and import settings.
- `ipad-pro-13-app-store-listing-06-tandem-account.png`: App Store listing screenshot for Tandem account setup.
- `ipad-pro-13-app-store-listing-07-apple-health.png`: App Store listing screenshot for Apple Health access.
- `ipad-pro-13-app-store-listing-08-data-handling.png`: App Store listing screenshot for data handling.
- `ipad-pro-13-app-store-listing-09-developer.png`: App Store listing screenshot for diagnostics and support export.

The iPhone Duo screenshots are captured from an iPhone Duo simulator (Xcode 27.1 or later) using the same iPhone screenshot test, once per display. App Store Connect has one set of ten slots shared by the outer and inner displays. The portrait sizes are `1398 × 2034` for the outer display and `2007 × 2853` for the inner display. XCUITest and `simctl` cannot fold the simulator, so the script pauses before each pass: set the simulator to **Closed** in Device Hub for the outer display, then **Open** for the inner display, and press Return. It builds once, and fails if an image does not match the expected size for that display. Run it from an interactive terminal:

```sh
Scripts/ios/capture-iphone-duo-app-store-screenshots.sh
```

For a non-interactive run, such as from an agent, set the fold state first and capture one display per run with `DUO_DISPLAY=outer` (Closed) or `DUO_DISPLAY=inner` (Open).

The default writes portrait sets as `iphone-duo-outer-app-store-listing-*.png` and `iphone-duo-inner-app-store-listing-*.png`. For the inner display in landscape, set the simulator to **Open** and run:

```sh
DUO_DISPLAY=inner SCREENSHOT_ORIENTATION=landscape Scripts/ios/capture-iphone-duo-app-store-screenshots.sh
```

This writes the `iphone-duo-inner-landscape-app-store-listing-*.png` set at `2853 × 2007` alongside the portrait sets. The Duo outer display capture uses portrait.
