# Photo-Borders
App to easily edit photo style and export for instagram carousel in maximum quality.

## What it does

- **Layouts:** one photo, two stacked, one photo across two swipeable slides, swapped centres, or a cut-out subject over a four-photo grid.
- **Borders:** adjustable width and colour. Cropping and zooming never change the border.
- **Text:** English or Chinese, any installed font, in front of or behind the subject.
- **Automatic masks:** made on the Mac with Apple's Vision framework. Photos are not uploaded anywhere.
- **Export:** presets for Instagram shapes, plus your own saved presets. JPEG or PNG, sRGB.

Original photos are only read, never changed.

## Build

Needs macOS 14 or later and Apple's Command Line Tools (`xcode-select --install`). Xcode is not needed. Built and tested only on macOS 27 with Apple silicon.

```bash
./src/build.sh
```

This makes `Photo Borders.app` in this folder. Move it to Applications to install it.

## Code

| File | Contents |
|---|---|
| `src/Engine.swift` | Layouts, rendering and saving files |
| `src/Cutout.swift` | Subject and sky masks |
| `src/Text.swift` | Text, fonts and export presets |
| `src/App.swift` | Windows, controls and autosave |

The current post and saved presets are kept in `~/Library/Application Support/Photo Borders/`.

## Known limits

- Thin details against the sky, such as masts and scaffolding, can be lost or keep a pale edge.
- In "all but the sky" mode, pale walls or roads can be mistaken for sky.
