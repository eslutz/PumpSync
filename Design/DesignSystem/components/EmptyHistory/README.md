# EmptyHistory

The placeholder shown in the history area until a sync saves records.

Hand-written from `PumpSync/Sources/UI/SyncView.swift`.

## Anatomy
A semibold body title and a subheadline message in `secondary-text`, centred, with `space-4` between them. It is padded `space-28` vertically and `space-16` horizontally, inside a 1pt dashed outline (4pt dash, 3pt gap) in `secondary-text` at `opacity-empty-outline`, with `radius-empty` corners and no fill.

## Rules
Use it in place of history rows that would only say nothing was new. Never show both. VoiceOver reads it as one element.
