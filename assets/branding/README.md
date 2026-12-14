# ssh-transferd — original mascot branding

All images derive from the original yellow fugu / blue whale mascot. No new drawing was used.

- `avatar/avatar-original.png`: unchanged original artwork.
- `avatar/avatar-github-512.png`: 512×512 avatar on original background.
- `avatar/avatar-transparent.png`: full-resolution artwork with the outside background removed.
- `favicons/`: transparent-corner PNGs at 16, 32, 48, 64, 96, 128, 192, 256 and 512 px; ICO containing 16, 32, 48 and 64 px; opaque 180 px Apple touch icon.
- `sprites/8-colors/`, `sprites/16-colors/`: indexed PNGs at 16, 24, 32, 48, 64, 96 and 128 px, with fixed palettes, no dithering and binary transparency. The maximum color count includes the transparent entry (index 0). Some small sprites use fewer entries. Scale using nearest-neighbor for crisp edges.
- `palettes/`: GIMP GPL and RGBA JSON palettes. GPL is a palette file format here, not a software license.
- `preview.png`: visual overview.

The tiny sprites and favicons are faithful pixel reductions, not individually hand-pixelled redesigns. White areas inside the mascot are retained.

## HTML example

```html
<link rel="icon" href="/favicon.ico" sizes="any">
<link rel="icon" type="image/png" sizes="32x32" href="/favicon-32x32.png">
<link rel="apple-touch-icon" sizes="180x180" href="/apple-touch-icon.png">
```
