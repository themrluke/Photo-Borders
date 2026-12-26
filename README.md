# Photo-Borders

<img src="icon/icon.png" width="128" alt="Photo Borders icon">

App to easily edit photo style and export for instagram carousel in maximum quality.

## What it does

- **Layouts:** one photo, two stacked, one photo across two swipeable slides, swapped centres, boxes with four photos, two or three boxes on a background photo, or a 2x2 grid, with or without a cut-out subject on top.
- **Photo size:** on slides with one photo, two stacked or a swipe pair, choose anything from the whole photo to filling the slide. In between, the frame grows and the photo's sides are cropped, while the borders beside it stay as they are. Zoom changes what is inside the frame.
- **Full screen:** click the two arrows beside Export, or press Shift-Command-F, to fill the whole display, beside the notch too. Push the pointer to the top for the menu bar. Escape goes back.
- **Borders:** adjustable width and colour. Cropping and zooming never change the border.
- **Text:** English or Chinese, any installed font, in front of or behind the subject.
- **Automatic masks:** made on the Mac with Apple's Vision framework. Photos are not uploaded anywhere.
- **Export:** presets for Instagram shapes, plus your own saved presets. JPEG or PNG, sRGB.

Original photos are only read, never changed.

## How to use it

1. **Add photos.** Drop them on the window or click **Add photos**. Each photo gets its own slide: tall photos fill it, and wide ones are shown whole with the same side borders. The other choices in the **Add photos** menu pick a different layout. Use HEIC, JPEG or similar files, not RAF.
2. **Choose a layout.** Click a slide on the left, then pick its **Layout** on the right. Drag slides in the list to reorder them. Press Delete to remove one. As in Finder, Shift-click selects a run of slides, Command-click adds or takes away one, and Command-A selects them all, to delete, move or export together.
3. **Position each photo.** Drag it to move it, and scroll or pinch to zoom. Double-click to reset it. A warning appears if you zoom past full resolution. If it isn't level, use the **Rotate** slider, or click **Auto level** to straighten it from the upright and level lines in the photo. It zooms in just enough to leave no empty corners. To swap a photo, point at it and click **Replace**, or drop a new one on it. Right-click for more. A photo renamed from `.heic` to `.HIF`, or the other way, is found again by itself.
4. **Set the border.** Change **Width** and **Colour** on the right. This applies to every slide. Turn off **Same width everywhere** to set the sides, top and bottom, and middle gap separately.
   To give one slide a different border, or none, move **Border width** under **This slide**. That slide then ignores the shared border and is marked in the slide list. The small arrow makes it follow the shared border again. Stacked photos also have their own **Gap between photos**.
5. **Export.** Click **Export**, choose a preset, then pick a folder. It starts in the last one you used. The slides are saved there in a new folder, numbered in posting order.
6. **Post.** When the export finishes, click **AirDrop all** on the same page and pick your iPhone. Then add the slides to Instagram in number order.

To set an exact value, click the number above a slider, type, and press Return. The small arrow next to each slider puts it back to its default. For the gap between halves or cut-out backgrounds, that is the border width.

Your post is saved as you work and comes back when you reopen the app. **New post** clears it and leaves one empty slide, but does not touch your photos or exports. **Undo** (Command-Z) and **Redo** (Shift-Command-Z) cover everything, including New post, until you quit.

### Text

Click **Add text**, type in English or Chinese, and drag it into place. It snaps to the centre, and a pink line shows when it has; hold Command to move it freely. Choose its font, size, colour, opacity and spacing on the right, or turn on **Vertical**.

You do not need a grid or a cut-out layout for this. It works on a single photo.

Press Return for a new line, then use the three **Align lines** buttons to line it up left, centre or right, and **Line spacing** to move the lines closer or further apart.

Click **Font** to see every font drawn in its own style. Point at one to try it on the slide, and click to keep it.

Text starts **behind the subject**; turn that off to put it in front. If the wrong thing is covering the text, change **In front of the text**:

- **The subject:** a person, vehicle or object.
- **All but the sky:** best for buildings and skylines. Lower **Sky reach** if parts of a building are treated as sky.

### Fixing a mask by hand

Click **Fix mask by hand** in the text or subject settings. Pink is the part that stays in front. Paint to add to it, or choose **Remove** to take parts away; holding Option swaps the two. **Feather** sets how softly the brush fades out. Trim edge and Soften edge work on what you paint as well as on what the app found. Scroll to move around the photo and pinch to zoom, which also makes the brush finer. **Clear all** goes back to the mask the app found. If the app finds no subject, you can paint one from nothing.

### 2x2 grid

Choose **Add photos > 2x2 grid**. Every four photos fill one grid. It starts with no border and no gaps, on that slide only; **Border width** and **Gap between photos** change that.

Turn on **Subject on top** to lay a person or subject over the grid, then add their photo in the box that appears. They are cut out automatically. Switching it off keeps their photo for later. Drag it to move it, and use **Size**, **Trim edge** and **Soften edge** to adjust it. For a difficult subject, fix the mask by hand, or use a transparent PNG made in another app.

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
| `src/Level.swift` | Rotating a photo, and Auto level |
| `src/Wide.swift` | Full screen, beside the notch too |
| `src/Text.swift` | Text, fonts and export presets |
| `src/App.swift` | Windows, controls and autosave |
| `icon/` | Draws the app icon (`icon/make.sh`) |

The current post and saved presets are kept in `~/Library/Application Support/Photo Borders/`.

## Known limits

- Thin details against the sky, such as masts and scaffolding, can be lost or keep a pale edge.
- In "all but the sky" mode, pale walls or roads can be mistaken for sky.

## Tests

`./tests/run.sh` builds the app's code with the tests and runs them, using made-up pictures only. GitHub runs them on every push to `main` and every pull request.
