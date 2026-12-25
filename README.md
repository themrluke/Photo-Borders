# Photo-Borders

<img src="icon/icon.png" width="128" alt="Photo Borders icon">

App to easily edit photo style and export for instagram carousel in maximum quality.

## What it does

- **Layouts:** one photo, two stacked, one photo across two swipeable slides, swapped centres, boxes with four photos, two or three boxes on a background photo, or a cut-out subject over a four-photo grid.
- **Borders:** adjustable width and colour. Cropping and zooming never change the border.
- **Text:** English or Chinese, any installed font, in front of or behind the subject.
- **Automatic masks:** made on the Mac with Apple's Vision framework. Photos are not uploaded anywhere.
- **Export:** presets for Instagram shapes, plus your own saved presets. JPEG or PNG, sRGB.

Original photos are only read, never changed.

## How to use it

1. **Add photos.** Drop them on the window or click **Add photos**. "Arrange automatically" gives portraits a slide each and stacks landscapes in twos; the other choices in that menu pick one layout for everything. Use HEIC, JPEG or similar files, not RAF.
2. **Choose a layout.** Click a slide on the left, then pick its **Layout** on the right. Drag slides in the list to reorder them. Press Delete to remove one.
3. **Position each photo.** Drag it to move it, and scroll or pinch to zoom. Double-click to reset it. A warning appears if you zoom past full resolution.
4. **Set the border.** Change **Width** and **Colour** on the right. This applies to every slide. Turn off **Same width everywhere** to set the sides, top and bottom, and middle gap separately.
5. **Export.** Click **Export**, choose a preset, then pick a folder. It starts in the last one you used. The slides are saved there in a new folder, numbered in posting order.
6. **Post.** When the export finishes, click **AirDrop all** on the same page and pick your iPhone. Then add the slides to Instagram in number order.

To set an exact value, click the number above a slider, type, and press Return. The small arrow next to each slider puts it back to its default. For the gap between halves or cut-out backgrounds, that is the border width.

Your post is saved as you work and comes back when you reopen the app. **New post** clears it, but does not touch your photos or exports.

### Text

Click **Add text**, type in English or Chinese, and drag it into place. Choose its font, size, colour, opacity and spacing on the right, or turn on **Vertical**.

You do not need a grid or a cut-out layout for this. It works on a single photo.

Click **Font** to see every font drawn in its own style. Point at one to try it on the slide, and click to keep it.

Text starts **behind the subject**; turn that off to put it in front. If the wrong thing is covering the text, change **In front of the text**:

- **The subject:** a person, vehicle or object.
- **All but the sky:** best for buildings and skylines. Lower **Sky reach** if parts of a building are treated as sky.

### Cut-out on a grid

Choose **Add photos > Cut-out on a grid**. Pick four background photos, then the photo with the subject. The subject is cut out automatically. Drag it to move it, and use **Size**, **Trim edge** and **Soften edge** to adjust it. For a difficult subject, use a transparent PNG made in another app instead.

### Swapped centres

Two halves, each with the other photo in a box in the middle. Set **Box width** and **Box height** on the right. All four crops move separately.

### Boxes, four photos

Like swapped centres, but with four different photos: A with B in its box on top, and C with D in its box below. Choose **Add photos > Boxes, in fours** and pick them in filename order A, B, C, D, or change a slide's **Layout** and drop a photo into each space.

### Two or three boxes on a photo

One background photo with equal boxes stacked on top of it. Choose **Add photos > Three boxes on a photo** (or two), pick the background, then the photos for the boxes. Set **Box width**, **Box height** and **Gap between boxes** on the right. Turn on **Background subject in front of boxes** to let a person in the background overlap them. For a background that fills the slide, set the border width to 0.

### Export presets

| Preset | Size in pixels |
|---|---|
| Instagram 3:4, tallest | 1080 x 1440 |
| Instagram 4:5 | 1080 x 1350 |
| Instagram square 1:1 | 1080 x 1080 |
| Instagram landscape 1.91:1 | 1080 x 566 |
| Instagram Story 9:16 | 1080 x 1920 |
| Archive 3:4, large lossless | 3240 x 4320 PNG |

To make your own, change the options, type a name and click **Save**. Every slide in a post has the same shape, so check your crops after changing it.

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
| `icon/` | Draws the app icon (`icon/make.sh`) |

The current post and saved presets are kept in `~/Library/Application Support/Photo Borders/`.

## Known limits

- Thin details against the sky, such as masts and scaffolding, can be lost or keep a pale edge.
- In "all but the sky" mode, pale walls or roads can be mistaken for sky.
