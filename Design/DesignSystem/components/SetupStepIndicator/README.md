# SetupStepIndicator

The four setup steps (Connect Tandem, Allow Apple Health, Confirm insulin, Choose history) shown across the top of each setup screen, or as an overview on Welcome.

Hand-written from `PumpSync/Sources/UI/SetupComponents.swift`.

## When to use
- At the top of setup screens A2–A5, with `current` set from 1 to 4.
- On Welcome with `current: nil`, which shows the overview: markers in `accent-wash` with `accent` numerals, and connectors in `accent` at `opacity-overview-connector`.

## States
- **Done:** a `status-positive` disc with a bold checkmark in `on-positive` (white in light mode, black in dark mode). The connector into the step is `status-positive`.
- **Current:** a `prominent-action` disc with a white bold numeral (subheadline), and the title in footnote semibold `label`.
- **Upcoming:** a 2pt `secondary-text` ring and numeral. The connector is `secondary-text` at `opacity-upcoming-connector`.

Markers are `size-step-marker` (28pt, scaled relative to footnote). Connectors are `size-connector` (2pt). Titles are footnote, centred, with 2pt side padding.

## Accessibility
At accessibility text sizes the steps stack vertically: marker and title in a row (`space-12`), with rows `space-10` apart. The whole indicator is one element, read as "Step 2 of 4, Allow Apple Health", or the four titles for the overview.

Contrast: the checkmark uses `on-positive` because white on dark-mode `status-positive` (#30d158) is only 2.0:1. With `on-positive` it is 5.1:1 in light mode and 10.4:1 in dark mode.
