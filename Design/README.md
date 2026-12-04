# PumpSync design

The PumpSync iPhone design is kept as SVG files, one per screen, exported from the updated PumpSync design canvas:

- [`Light/`](Light): 22 screens in light mode.
- [`Dark/`](Dark): the same 22 screens in dark mode.

Each screen is 390 × 844 pt and named after its screen code:

- A1 to A6: welcome, the three setup steps, their error and denied states, and the first import.
- B1 to B6: the Sync screen in each state (up to date, syncing in three phases, couldn't sync, some records skipped, out of date) and sync details.
- C1 to C4: Settings, Tandem account (with remove and change sign-in), insulin concentration, and Apple Health.

Shapes and icons are vectors, and text is live text set in SF Pro Text (below 20 pt) and SF Pro Display (20 pt and above). The files open in any browser and import as editable layers into Figma, Sketch, Illustrator, Affinity Designer and Inkscape. Install SF Pro from Apple to see the intended typeface; editors substitute another font without it. Drop shadows are not included.

App source is the reference for current behavior and copy, and the asset catalog is the reference for colours. The SVG files are design material only; they are not included in the iOS app bundle.
