# RecentSyncRow

One row in the Sync history: a single run, or several checks in a row that found nothing new.

Hand-written from `PumpSync/Sources/UI/SyncView.swift` and `PumpSync/Sources/UI/RecentSync.swift`.

## Anatomy
- **Icon:** title3, 28pt wide, coloured by outcome (see the README's iconography table).
- **Title:** body semibold, for example "12 records saved", "12 saved, 3 skipped", "Sync failed" or "No new records".
- **Subtitle:** footnote in `secondary-text`, either the failure reason or "40 received · 28 already in Apple Health".
- **Time:** subheadline in `secondary-text`, right-aligned. A folded quiet row shows a time range.

Gaps are `space-12` (icon to text) and `space-2` (title to subtitle). Rows are at least `size-tap` tall with `space-4` vertical padding. They are grouped in sections by day ("Today", "Yesterday", or an abbreviated date).

## Accessibility
At accessibility sizes the time moves under the title. Each row is one combined element.
