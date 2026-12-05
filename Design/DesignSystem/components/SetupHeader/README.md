# SetupHeader

The icon tile, large title and explanation at the top of a setup screen.

Hand-written from `PumpSync/Sources/UI/SetupComponents.swift`.

## Anatomy
- **Tile:** an SF Symbol at `.title` in `accent`, on a `size-header-tile` (56pt) square with continuous `radius-tile` corners, filled with `accent-wash`. It is hidden from VoiceOver.
- **Title:** `large-title` bold in `label`, marked as a header.
- **Subtitle:** body in `secondary-text`.

Gaps are `space-14` from tile to text and `space-8` from title to subtitle.

## Consumer provides
`systemImage`, `title` and `subtitle`. Write the title as the step's goal ("Connect Tandem") and the subtitle as one or two plain sentences explaining why.

## Related
The Welcome screen uses a larger variant: a 72pt `prominent-action` tile with `radius-app-icon` corners and the white `arrow.triangle.2.circlepath` symbol.
