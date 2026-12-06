# PumpSync design

The PumpSync iPhone design is kept as SVG files, one per screen, exported from the updated PumpSync design canvas:

- [`Light/`](Light): 24 screens in light mode.
- [`Dark/`](Dark): the same 24 screens in dark mode.

Each screen is 390 × 844 pt and named after its screen code:

- A1 to A7: welcome, the four setup steps (Connect Tandem, Allow Apple Health, Confirm insulin, Choose history), their error, denied and confirmation states, the first import and a first sync with nothing new.
- B1 to B6: the Sync screen in each state (up to date, syncing in three phases, couldn't sync, some records skipped, out of date) and sync details.
- C1 to C4: Settings, Tandem account (with remove and change sign-in), insulin concentration, and Apple Health.

Shapes and icons are vectors, and text is live text set in SF Pro Text (below 20 pt) and SF Pro Display (20 pt and above). The files open in any browser and import as editable layers into Figma, Sketch, Illustrator, Affinity Designer and Inkscape. Install SF Pro from Apple to see the intended typeface; editors substitute another font without it. Drop shadows are not included.

App source is the reference for current behavior and copy, and the asset catalog is the reference for colours. The SVG files are design material only; they are not included in the iOS app bundle.

## Design system

[DesignSystem/](DesignSystem/README.md) is the PumpSync design system extracted from the code. It holds the colour, type, spacing, radius and size tokens (`tokens.json`), a brand book with writing, colour and accessibility rules, and guidelines for 11 setup and Sync components, each with a static HTML preview. It mirrors the private PumpSync Design System artifact on claude.ai. It doesn't copy the app icon layers or the screens above; its asset notes point at `PumpSync/Resources/AppIcon.icon/Assets/` and at `Light/` and `Dark/`.

To update it, edit the artifact, copy its files (everything under `project/` except `design-system.json`) into `DesignSystem/`, and run `python3 Scripts/sync-design-system.py` from the repository root. The script compiles `tokens.css` from `tokens.json` and adds a block that follows the system's light or dark setting. It also links `tokens.css` and `components/bundle.css` from every preview, so the previews open as plain files. `--check` reports drift without changing anything. To view the previews, serve the folder over HTTP, for example with `python3 -m http.server`.

The SwiftUI code and the asset catalog remain the source of truth for what ships. The previews are web renditions, not verified native or Liquid Glass fidelity.
