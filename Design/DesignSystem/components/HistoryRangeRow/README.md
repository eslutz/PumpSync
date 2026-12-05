# HistoryRangeRow

A selectable option row, used to pick how much history the first import brings in (A4).

Hand-written from `PumpSync/Sources/UI/SyncView.swift`.

## Anatomy
- **Title:** body in `label`, semibold when selected.
- **Detail (optional):** subheadline in `secondary-text`, `space-2` below the title.
- **Selection:** a trailing semibold `checkmark` in `accent`, `space-10` from the text.

Rows are at least `size-tap` tall, and the whole row is tappable. A selected row adds the `.isSelected` accessibility trait.

Options come from `InitialImportRange`: Start from now (the default), Past 2 days, Past 7 days and Past 14 days.
