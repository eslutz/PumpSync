# SetupNotice

A problem on a setup screen, shown as a row. It carries its status in the icon and title only.

Hand-written from `PumpSync/Sources/UI/SetupComponents.swift`.

## Tones
- **failure:** `status-negative`, for example "Sign-in not accepted" (A2e).
- **warning:** `status-warning`, for example "Apple Health access is off" (A3d).

## Anatomy
An `exclamationmark.circle` glyph at title3 in the tone colour, then a semibold title in the tone colour and a subheadline message in `secondary-text`. The gaps are `space-12` (icon to text) and `space-3` (title to message), with `space-4` vertical padding. The row keeps the standard section background. Never tint it.

## Consumer provides
`tone`, `title` (what happened, a few words) and `message` (what to do next). VoiceOver reads it as one combined element.
