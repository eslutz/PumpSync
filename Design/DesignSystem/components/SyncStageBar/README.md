# SyncStageBar

Three segments (Prepare, Download, Save to Health) that show where a sync is.

Hand-written from `PumpSync/Sources/UI/SyncStatusCard.swift`.

## States
- **Passed:** a capsule in `accent`.
- **Current:** `accent` at `opacity-stage-current`.
- **Pending:** system secondary at `opacity-stage-pending`.

Each capsule is `size-stage-bar` (5pt) tall, with a caption label `space-6` below it in `label` (reached) or `secondary-text` (pending). Segments are `space-6` apart and share the width equally.

## Accessibility
The bar is one element: "Sync progress", with the value "Step 2 of 3".
