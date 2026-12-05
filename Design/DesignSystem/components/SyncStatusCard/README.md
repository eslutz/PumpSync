# SyncStatusCard

The Sync screen's status: what happened, what is happening, or what to fix.

Hand-written from `PumpSync/Sources/UI/SyncStatusCard.swift`.

## Tones
| Tone | Colour | Typical title |
| --- | --- | --- |
| success | `status-positive` | Up to date |
| progress | `accent` | Syncing |
| warning | `status-warning` | Some records skipped, Out of date |
| failure | `status-negative` | Couldn’t sync |

## Anatomy
- **Icon:** an SF Symbol at title2 in the tone colour, in a 28pt frame. While syncing it is a spinner, unless Reduce Motion is on.
- **Title:** `title-3` semibold in the tone colour, marked as a header.
- **Lines and an optional notice:** subheadline in `secondary-text`.
- **Footer:** while syncing, a `SyncStageBar`. Otherwise, a row of `DependencyChip`s.

Gaps are `space-12` (icon to text), `space-3` (title to lines) and `space-14` (head to footer). The card sits in its own section with `radius-status`, and the background is always `surface-grouped`.

## Consumer provides
A `SyncHomeStatus` (tone, systemImage, title, lines, optional notice and stage), plus chips.
