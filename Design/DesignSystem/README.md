# PumpSync

Tandem pump records, copied into Apple Health.

PumpSync is a native SwiftUI iPhone app. This system is taken from its source: the asset catalog's colours, the type, spacing and shapes used in `PumpSync/Sources/UI`, and the components that make up the setup and Sync screens. The app is plain iOS on purpose. It uses inset grouped forms, the system font, SF Symbols and Liquid Glass buttons. Its own character comes from one calm blue, three status colours used sparingly, and careful, plain copy.

## Principles

1. **Native first.** Use system controls, `Form` with `.insetGrouped` lists, SF Pro and SF Symbols. Add a custom view only when the system has nothing for the job, such as the step indicator or the stage bar.
2. **Status lives in the icon and title.** The status card and setup notices keep the standard `surface-grouped` background. Only the glyph and the title take `status-positive`, `status-warning` or `status-negative`. Never tint a card or a row.
3. **One primary action per screen.** Setup screens pin a single full-width `prominent-action` capsule to the bottom, within the readable width. Everything else is a plain or bordered button.
4. **Readable at every size.** All text uses Dynamic Type styles. At accessibility sizes, horizontal layouts stack (step indicator, history rows, imported types) and pinned notes move into the scroll. Every tappable thing is at least `size-tap` (44pt) tall.
5. **Supporting text is high contrast.** Use `secondary-text` (7:1 on grouped backgrounds), not the system secondary label, for all supporting copy.

## Content fundamentals

PumpSync talks to people with diabetes about their own medical records. Write calmly, plainly and specifically.

- **Name things the way people know them.** "Tandem", "Apple Health", "records", "sign-in". Avoid internal words such as samples, ingest, payload or HealthKit.
- **Say what happened, then what to do.** Use "Couldn’t reach Tandem" or "Tandem sign-in needs updating", not error codes.
- **Sentence case everywhere**, including buttons: "Get started", "Start first import", "Check again", "Reconnect to Tandem".
- **Buttons are verbs** naming the outcome: "Allow Apple Health access", "Open Health app".
- **Counts are exact and inflected.** Use "1 record saved", "12 saved, 3 skipped", "4 checks" and "All records already in Apple Health".
- **Typographic punctuation.** Use curly apostrophes (Couldn’t, pump’s) and a middle dot for joined facts ("40 received · 12 already in Apple Health").
- **Reassure about privacy in one line:** "Your Tandem sign-in stays on this iPhone and is sent only to Tandem."

| Instead of | Write |
| --- | --- |
| Sync error (401) | Tandem sign-in needs updating |
| 0 samples imported | No new records |
| HealthKit authorization denied | Apple Health access is off |
| Import data | Start first import |

## Visual foundations

**Colour.** The ground is `background-grouped` with `surface-grouped` sections. Text is `label` and `secondary-text`. `accent` is the tint for links, checkmarks, in-progress status and header icons. `prominent-action` fills the one primary button. In dark mode it is deeper than `accent`, so its white `on-accent` label stays at 5:1. The status colours mean one thing each: `status-positive` for done or saved, `status-warning` for partial or needs attention, `status-negative` for failed. `destructive-action` is for removing things only. Every status hue differs in lightness from its neighbours as well as in hue. Status is never shown by colour alone: there is always a glyph and words.

**Type.** The design uses SF Pro Text below 20pt and SF Pro Display at 20pt and above. Titles use `large-title` (bold). The status title is `title-3` semibold. Supporting copy is mostly `subheadline`, with small labels in `footnote` and `caption`. Emphasis comes from weight (semibold), not size or colour.

**Space and shape.** Use the 16pt gutter (`space-16`) and inner gaps of `space-12` (icon to text), `space-14` (header blocks), `space-8` (title to subtitle) and `space-2`–`space-3` (title to detail). Shapes are continuous rounded rectangles and capsules. Sections use `radius-section` (22), the status card `radius-status` (26), header tiles `radius-tile` and controls `radius-capsule`. There are no drop shadows. Depth comes from the system's Liquid Glass on buttons and bars.

**Motion.** The app relies on system motion only. When Reduce Motion is on, the status card shows its static icon instead of a spinner.

## Layout patterns

- **Setup screens** (A1–A7) have a step indicator, then a `SetupHeader`, bare rows drawn straight on the background (`setupBareRow`), and pinned actions (`setupActions`): an optional footnote plus `SetupPrimaryButton`, with `space-16` side and bottom padding and `space-8` top padding.
- **Sync screen** (B1–B6) has the status card section first, then history grouped by day ("Today", "Yesterday", date) with `RecentSyncRow`s. Before any records are saved, an `EmptyHistory` placeholder takes the place of the rows. A "Sync now" toolbar button sits top right.
- **Settings** (C1–C4) is a standard inset grouped form with `SectionHeader` titles in `secondary-text`.

## Iconography

SF Symbols only, sized by the text style they sit next to, and tinted by meaning:

| Meaning | Symbol | Colour |
| --- | --- | --- |
| Saved / up to date | `checkmark.circle.fill` | status-positive |
| Partial / needs attention | `exclamationmark.circle.fill` | status-warning |
| Failed | `exclamationmark.triangle.fill` | status-negative |
| Nothing new / canceled | `minus.circle` | label-quiet |
| Skipped / deferred | `clock` | label-quiet |
| Setup problem | `exclamationmark.circle` | tone colour |
| Sync / app mark | `arrow.triangle.2.circlepath` | on-accent on prominent-action |
| Apple Health | `heart` | accent |
| Privacy | `lock`, `lock.shield` | secondary-text |

The app icon (asset group **Icon**) has two white sync arrows around a white pump and tubing, on the system's automatic blue gradient (extended sRGB 0, 0.60, 0.78). The arrows have 15% translucency and both layers carry a neutral 15% shadow. Use the layers as given and never redraw them.

## Accessibility checklist

- Text meets 4.5:1 in both appearances. `secondary-text` is held to 7:1 on grouped grounds.
- The asset catalog defines Increased Contrast variants for `destructive-action`.
- A glyph on a `status-positive` fill uses `on-positive`, which is black in dark mode. White would be only 2.0:1 there. This keeps the done-step checkmark at 10.4:1.
- Custom views combine children into one accessibility element with a spoken label, for example "Step 2 of 4, Allow Apple Health" or "Sync progress, Step 2 of 3".

## Not synced

- **Components are static web renditions.** The app's components are SwiftUI, so there is no JavaScript bundle. Each component's preview is hand-written HTML/CSS (in `components/bundle.css`) from the Swift file its README names.
- **Fonts.** SF Pro is not bundled because it is Apple's system font. Previews fall back to the system UI font.
- **Icons.** SF Symbols are not included. Previews draw simple stand-in glyphs.
- **Not tokenised:** Liquid Glass (`.glassProminent`) materials, the app icon's gradient, and the Increased Contrast colour variants. The variants are noted on `destructive-action`.
- **Screens.** The 48 design screens (24 in light and 24 in dark) are SVG files in `Design/Light/` and `Design/Dark/` in the repository. They aren't copied here.
