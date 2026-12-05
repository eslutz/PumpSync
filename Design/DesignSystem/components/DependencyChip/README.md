# DependencyChip

A capsule naming one connection the sync depends on, shown under the status title.

Hand-written from `SyncChipRow` in `PumpSync/Sources/UI/SyncStatusCard.swift`.

## Anatomy
Footnote text in `label` with a leading SF Symbol, `space-4` apart, on a `fill-tertiary` capsule with 9pt side padding, at least `size-chip` (30pt) tall. The symbol is the dependency's own icon in `status-positive`. When the dependency needs attention, the symbol is `exclamationmark.circle.fill` in `status-warning`, and VoiceOver adds "Needs attention".

## Layout
Chips are `space-6` apart and wrap onto new lines through `FlowLayout` when text is large.
