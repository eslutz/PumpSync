# App Store previews

Each device type gets up to three previews, each a different part of the app recorded from the simulator with demo data. Shots play at normal speed (typing a little faster) and crossfade where the cut skips time. Captions sit on a brand band above the screen, so they never cover the app, and each preview ends on a card that says the app needs a Tandem Source account and is a one-time purchase.

| Device | Preview | File | Recordings | Video size |
| --- | --- | --- | --- | --- |
| iPhone | 1. Get set up | `pumpsync-iphone-1-setup.mp4` | `iphone` | 886 × 1920 |
| iPhone | 2. Everyday use | `pumpsync-iphone-2-everyday.mp4` | `iphone` | 886 × 1920 |
| iPhone Duo | 1. Set up closed, open it up | `pumpsync-duo-1-unfold.mp4` | `duo-outer`, `duo-inner-portrait` | 886 × 1920 |
| iPhone Duo | 2. Everyday use, open in landscape | `pumpsync-duo-2-everyday-landscape.mp4` | `duo-inner` | 1920 × 886 |
| 13-inch iPad | 1. Get set up | `pumpsync-ipad-1-setup.mp4` | `ipad` | 1600 × 1200 |
| 13-inch iPad | 2. Everyday use | `pumpsync-ipad-2-everyday.mp4` | `ipad` | 1600 × 1200 |
| 13-inch iPad | 3. Works at any size | `pumpsync-ipad-3-any-size.mp4` | `ipad-multitask` | 1600 × 1200 |

Get set up covers Welcome, the Tandem Source sign-in, allowing Apple Health access, the insulin concentration, choosing 14 days of history and the first sync. The story launches with `--pumpsync-screenshot-health-setup`, so the Health step always shows; allowing it grants synthetic access and never opens the system sheet. The iPhone footage is a little smaller than the frame's width, so the caption band clears the Dynamic Island when the video plays full screen. Everyday use covers Sync details, Sync now, and Settings > Apple Health. Works at any size hides and shows the sidebar, shrinks the window twice so the layout goes from two panes to one column, floats it in Slide Over, fills the screen again, and turns the iPad to portrait. It leaves out snapping to half the screen: in a single-window simulator take, Move & Resize > Left sent the window into Slide Over instead.

Before release, regenerate the previews from current captures and review the sign-in caption. The app sends requests to Tandem and saves credentials in Keychain. Check that the regional disclosure is visible and that manual sync is available at the recorded tap. Setup footage must include the Apple Health step and the Allow action. A take that skips them cannot be used with this storyboard.

At release time, attach the seven verified MP4s and their SHA-256 checksums to the tagged PumpSync GitHub Release. Use those MP4s for App Store Connect. Keep the listing screenshots in this repository.

## Make the previews

1. Record the raw footage on a Mac with Xcode:

   ```sh
   bash Scripts/ios/record-app-previews.sh iphone ipad ipad-multitask duo-outer duo-inner duo-inner-portrait
   ```

   The dedicated `PumpSync App Previews` scheme drives the story with `--pumpsync-app-preview`, a debug-only demo mode that never reaches Tandem, HealthKit or the import ledger. The script writes `<display>.mov` and `<display>.events.json` (beats, taps and element frames) to the git-ignored `TestResults/app-previews/raw/`. The Duo takes pause for you to set the fold state in Device Hub.

   Each take uses a new staging directory. The script checks the recording with `ffprobe` and checks the event order, orientation and end marker before replacing earlier raw footage. If a take fails, the script prints its temporary location. It restores the shared simulator’s appearance and leaves existing status bar overrides in place. The compositor also verifies the new MP4 before replacing the previous one.

   For `ipad`, the script switches the shared iPad simulator to Full Screen Apps so no resize corner shows. It restores the original windowing settings after the take, including on recording failure, and reboots when the settings change. A resized or Slide Over window shows the Home Screen and Dock, so `ipad-multitask` runs in Windowed Apps on its own simulator, `iPad Pro 13-inch (M5) App Previews`, which the script creates when it is missing. Before each multitasking take, the script reinstalls PumpSync and leaves only PumpSync on that simulator's Home Screen and in its Dock. Capture stops if both SpringBoard icon layout files are missing. The iPad's 13-inch simulator types and syncs more slowly than the iPhone's, so the iPad setup preview speeds up its sign-in and first sync in the storyboard.

2. Compose the previews (needs Node with Playwright, and ffmpeg):

   ```sh
   node Documentation/app-store/app-previews/source/compose.js \
     --raw TestResults/app-previews/raw --out TestResults/app-previews/previews --sheet
   ```

   [`source/storyboard.json`](source/storyboard.json) lists the videos and their shots, captions and end card. A video over 29.5 seconds is sped up evenly, by at most 1.2×. Name a video, or part of a name such as `iphone`, to compose only those. [`source/overlay.html`](source/overlay.html) draws the graphics. `--sheet` also writes a one-frame-per-second contact sheet for review.

The compositor checks that the highlighted history row fits within the recording and that its saved count matches Sync details. Run `node --test Scripts/tests/validate-preview-story.js` to check these rules without recording or encoding video.

Every output is checked with `Scripts/ios/verify-app-preview-media.sh`: H.264 High at 30 fps and about 11 Mbps, 15 to 30 seconds, an accepted size, and an inaudible stereo AAC track at 256 kbps.

## Apple's rules this follows

Previews show only the app's own UI, captured on device: no hands, device frames, or other apps (so no Health app footage). The multitasking preview runs on a simulator whose Home Screen and Dock hold only PumpSync, so no other app shows behind its windows. Captions and touch hotspots are allowed. No prices; the end card notes the Tandem Source sign-in the app needs. See [App Previews](https://developer.apple.com/app-store/app-previews/) and the [preview specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/app-preview-specifications/).
