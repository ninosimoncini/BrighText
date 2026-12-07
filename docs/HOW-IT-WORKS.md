# How BrighText works

Technical notes for developers. For installing the app, see the [README](../README.md).

BrighText is a SwiftUI app for iOS 18+, created by Nino. The app icon (`BrighText/AppIcon.icon`)
was designed by Nino in Icon Composer; Xcode renders it natively on iOS 26+ and generates flat
fallback images for iOS 18–25 at build time.

## Home

A black welcome screen: the BrighText title, a short description, and **Select a photo or
video**. Above them a typewriter writes soft phrases in real HDR light, with a glowing caret
that breathes slowly, framed by the same thin outline as selected text in the editor.

## Editing

- Four tools: **Add**, **Font**, **Color**, **Glow**.
- **Add** creates a text layer and opens the keyboard. Tap a text to select it (thin outline);
  tap it again (or double-tap) to type directly on the canvas. Tap empty space to deselect.
- Text wraps by word inside 85% of the media width. Line breaks are decided at a fixed
  reference size from the text, face, size and media aspect, so preview and export match exactly.
- **Font**: Helvetica Neue weights, italic, and a **Size** slider: letter size inside the fixed
  wrap width, so lines reflow.
- **Pinch** scales the whole block uniformly, like resizing a picture: the line breaks stay put
  and the glyphs are re-rendered at the new size (never a stretched bitmap). Independent of Size.
- **Glow** 0–100: 0 = reference white (203 nits, HLG 75%), 100 = HLG peak (1000 nits),
  even steps in HLG signal. New text starts at 64 (≈ 557 nits). The media itself is never brightened.
- Drag to move, pinch to scale, two-finger rotate. Only the selected layer changes.
- Moving snaps the text's center to the media's center lines (guide line + light haptic);
  rotation snaps every 45°. Both release after a few points / degrees.
- ✕ asks before discarding an edit.
- **Save** shrinks the media into a card with real export progress, then a checkmark.
  ✕ returns to the editor with all layers; **Back to Home** starts over.

## How the HDR works

- Brightness is a multiplier over SDR reference white in Core Image's extended linear space:
  1× = 203 nits (HLG 75%), 4.93× = 1000 nits (HLG peak). Only the text goes above 1.0.
- SDR sources decode with white at 1.0, so they land at HLG 75% unchanged; HLG/PQ sources keep their levels.
- **Video:** custom `AVVideoCompositing` (`TextVideoCompositor`) → HEVC Main10, HLG, BT.2020
  primaries + matrix (`VideoExporter`). Like iPhone recordings, files carry Dolby Vision 8.4
  per-frame metadata (`dvvC` + RPU, generated on device) and the `amve` viewing environment.
  They also carry HDR10 static metadata: mastering display (P3-D65, 1000 nits) and content
  light level measured from the composed frames (`HDRMetadata.swift`). Audio is passed
  through with the source's track structure (AAC default, spatial-audio alternate + fallback).
- **Photo:** HEIC with an ISO 21496-1 gain map (`PhotoExporter`). The primary image is the SDR
  fallback: the original's own SDR picture (an iPhone HDR photo's camera SDR rendition) with
  the text in plain white; the gain map restores the HDR text.
- **Preview:** `MTKView` with `wantsExtendedDynamicRangeContent`, rgba16Float, extended linear P3.

## Build & test

Signing: the project stores no team. Choose your team in Xcode, or put
`DEVELOPMENT_TEAM = YOURTEAMID` in `Config/Signing.local.xcconfig` (ignored by git).


```sh
xcodebuild -project BrighText.xcodeproj -scheme BrighText \
  -destination 'platform=iOS Simulator,name=iPhone 17' test
```

The simulator writes gain maps but can't decode them, so the two gain-map round-trip
tests are skipped there and run on a device. Dolby Vision generation is device-only too.

## Run on an iPhone

1. Connect the iPhone and unlock it; enable **Settings › Privacy & Security › Developer Mode**.
2. `open BrighText.xcodeproj`, pick your iPhone as the run destination, press **⌘R**
   (or build with `-destination 'id=<UDID>' -allowProvisioningUpdates`).
3. First launch with a free Personal Team: **Settings › General › VPN & Device Management**
   › your Apple Development certificate › **Trust**. Then launch again.

Free-team builds expire after 7 days; just run again from Xcode. A free team allows three
sideloaded apps per device: delete old builds if installation says the limit is reached.
