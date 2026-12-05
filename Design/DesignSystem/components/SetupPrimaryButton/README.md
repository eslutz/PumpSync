# SetupPrimaryButton

The single full-width action pinned to the bottom of a setup screen.

Hand-written from `PumpSync/Sources/UI/SetupComponents.swift`.

## Anatomy
A `.glassProminent` large button tinted `prominent-action` (a `radius-capsule` pill, `size-button` tall, at least `size-tap`). The label is body semibold in `on-accent`, centred and allowed to wrap. With `isWorking`, a white `ProgressView` sits `space-8` before the label.

## Placement
Wrap the screen in `setupActions(maximumWidth:)`. Actions stack `space-12` apart, with `space-16` side and bottom padding and `space-8` top padding, within the readable width. An optional footnote such as the privacy note sits above the button, except at accessibility sizes, where it moves into the scroll.

## Rules
- Use one per screen. Secondary choices ("Check again") are ordinary buttons in a section.
- The label is a sentence-case verb phrase naming the outcome: "Get started", "Reconnect to Tandem", "Start first import".
- The web rendition shows a flat fill. In the app the fill is Liquid Glass.
