# App Store Creative Assets

Images for the product page header and search results in App Store Connect (**App Information → Creative Assets**). They follow Apple's [creative asset specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/creative-assets-specifications) and [asset best practices](https://developer.apple.com/app-store/asset-best-practices/) as of December 5, 2026.

| File | Upload as | Size | Apple's art safe area (x, y, w × h) |
| --- | --- | --- | --- |
| `pumpsync-header-3840x1646.png` | Product page header | 3840 × 1646, 21:9 | 1097, 493, 1646 × 661 |
| `pumpsync-search-3840x2560.png` | Search results | 3840 × 2560, 3:2 | 836, 765, 2168 × 1030 |

Each placement gets its own art. Apple also accepts a single 5244 × 2950 universal asset for both placements, and search results down to 1920 × 1280; PumpSync doesn't use either.

All files are opaque 8-bit sRGB PNGs with no alpha channel, because Apple rejects transparency and requires PNG for the header.

## Content

- The app icon, built from the layers in `PumpSync/Resources/AppIcon.icon/Assets/`, and the phrase "Your pump records, in Apple Health." sit inside each safe area.
- The search results image shows the Sync screen's status card and history from the B1 "Up to date" design (`Design/Light/B1 Up to date.svg`), as Apple asks search art to show the app itself.
- The background uses the brand blues (`#0A72C2`, `#005FA8`, accent `#7EB8FF`) with sync arcs as auxiliary art, which may be cropped on some devices.
- No pricing, URLs, copyright symbols, awards, third-party logos or locations.
- The text is English. Add localized versions if the app gains other languages.

## Regenerating

```sh
node Documentation/app-store/creative-assets/source/render.js
```

The script needs Node with Playwright (Chromium) and ImageMagick. It renders `source/template.html` at each size, flattens the alpha channel and writes the PNGs here. The template asks for SF Pro and falls back to Inter where SF Pro isn't installed; the committed images use Inter.

Before submitting, check each image in App Store Connect's preview to confirm the safe area on all devices.
