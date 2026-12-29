# iSurface brand artwork

iSurface uses the stacked two-diamond mark (top bright cyan-blue, bottom deep blue).
The mark is derived from the project's own HerMemory two-diamond artwork, rotated 90°
counter-clockwise and placed on a white background for launcher icons.

Files:

- `icon-square-1024.png` — opaque white-background square master for iOS AppIcon sizes.
- `logo-transparent-1024.png` — transparent-background master for the in-app logo and wordmark.
- `mac-icon-1024.png` — macOS squircle icon master (matches the shipped `AppIcon.icns`).
- `menu-symbol-outline.svg`, `menu-symbol-filled.svg` — monochrome template glyphs for the macOS menu bar.

The AppIcon PNGs and `AppLogo.imageset/applogo.png` in `iOS/Assets.xcassets` and
`Mac/Assets.xcassets/AppIcon.appiconset` are pre-rendered from these masters, so normal
Xcode / XcodeGen builds compile them into `Assets.car` without extra steps.

Note: the macOS menu-bar image sets are still named `OpenDisplaySymbol` and
`OpenDisplaySymbolFilled` in `Assets.xcassets` only for source/binary compatibility.
Their artwork is the iSurface diamond mark. Do not run the legacy upstream
`tools/icon/export.py` to regenerate icons — it draws the upstream OpenDisplay smiley.
