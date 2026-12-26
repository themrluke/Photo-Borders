# Photo Borders: notes for Claude

A native Mac app that makes bordered Instagram posts from full-size photos. See README.md for features and the file list.

## Rules

- Photo quality comes first. Export from the full-size original, resize once, and never pass through a lossy intermediate file. Smaller copies are for the on-screen preview only.
- Original photos are only read. Never edit, move or rename them.
- Never commit photos or example pictures. `Examples/` and the built app are in `.gitignore`.
- Borders must be exactly even. Cropping and zooming must never change them. A swipe pair has no border at the join.
- Text goes behind the subject by default.
- Exporting never overwrites a file. A photo that can't be opened is reported before anything is saved.
- Old saved posts must still open, so new saved fields need to be optional.

## Build and install

- Build: `./src/build.sh`. Install: quit the app, then replace `~/Applications/Photo Borders.app` with the new build. Check first that no post is being edited.
- Only the Command Line Tools were available when this was written, not Xcode. SwiftUI's `@State` macro does not compile there, so screen state lives in `Store` as `@Published`.
- Saved data is in `~/Library/Application Support/Photo Borders/`: `last.json` (current post) and `presets.json`.

## How to check changes

The app's program is `Photo Borders.app/Contents/MacOS/PhotoBorders`.

- Export without opening the window: `PhotoBorders --render project.json output-folder`
- Make a project file from photos: `PhotoBorders --arrange project.json photo1 photo2 ...`
- Save a picture of the window: `open -n --env "PB_SNAP=project.json|picture.png" "Photo Borders.app"`

Run `./tests/run.sh` after every change. It takes about a minute, opens a window briefly, uses only made-up pictures and never touches the saved post. `./tests/run.sh window` runs only the window test. GitHub runs the same script (`.github/workflows/tests.yml`). Add a test for each new feature and each bug fixed.

It does not cover real photos, subject detection, or dragging with a real pointer. Check those by hand.

Look at the exported pictures as well as running checks.

## What was learned

- Instagram's help page gives 1080 px as the maximum width, and 3:4 to 1.91:1 as the supported shapes. It does not cover Stories; 1080 x 1920 is the usual size.
- JPEG 95% was measurably worse than 100%, so 100% is the default.
- Apple's subject detector works on a small copy of about 512 px. The app runs it twice, on the whole photo and then on just the subject, and refines the edge against the full-size photo.
- The detector finds no subject in skylines, so there is a separate sky mask. Its detection size is 900 px on purpose: 1600 px let the sky leak into towers. The default sky reach is 0.4, because 0.5 ate into grey towers.
- For text behind a subject, scale only the mask and reuse the photo pixels already rendered. Scaling a cut-out separately changed the edges.
- A file picker cannot open at a Finder tag. A folder of links to the tagged photos worked, but it was rejected as a hassle. Keep the normal picker.

- The resize leaves alpha at about 0.9995 in places, which let the border colour tint dark pixels by up to 4 levels. `solid()` fixes it. Solid-colour tests must now match exactly.
- To check for border leaks, render with two different border colours and a width of 0: the pictures must be identical.
- Compare versions as PNG. JPEG exaggerates one-level differences.
- Subject detection once gave a very slightly different edge (766 pixels, at most 5 levels) in one run of the same version. Repeat before blaming a change.

- A font being pointed at lives in `Store.tryFont` and is only drawn. Never write it into the post, or it would be saved and exported.
- While a slider's number is being typed, `Typing` handles Return and Escape itself, so they don't also press the export page's buttons.
- Words snap by their visible letters (`inkOffset`), not by their picture, which has uneven padding.
- When testing drags, build with `-O` and start each step after the last one finishes. Fixed timers got ahead of the screen and looked like lost drags.

- Never index `st.p.slides[i]` inside a control's binding. A control can ask once more after its slide is gone, and that crashed New post. Use `st.slide(_:)`, `photo(_:)` and `edit(_:)`.
- Loose words after a command are treated by macOS as files to open, and then no window appears. Give test settings as environment variables.
- Undo stores whole posts. Call `st.step()` before a separate action, or changes less than 0.6 seconds apart become one step.
- Brush strokes go onto the found mask before Trim and Soften, so those treat both alike. The brush window shows the finished mask, worked out again after each stroke (about 20 ms). `Stroke.feather` is nil for the old hard brush.
- SwiftUI's pinch gesture did nothing in the brush window, so `Brush` reads the trackpad's pinch events itself.
- The brush window draws the photo and mask once and only moves the finished pictures (`Placed`). Each part of it reads only what it needs from `Brush`. The Zoom slider follows at about 15 times a second, because redrawing it was two thirds of the cost of a zoom.
- Brush strokes are saved on the photo and laid over the found mask. The subject's own box still sets a cut-out's size, so painting never moves it.

- The 2x2 grid is saved as `cutout`, its first name. It has a subject when `photos` holds a fifth space, which every post from before the switch has, so those keep theirs. Without one, the photo waits in `Slide.parked`.
- `Slide.frameSize` runs from 0 (whole photo) to 1 (fills its space) and is saved as `whole` and `grow`. It changes the frame, never the photo's zoom.
- `Store.sel` is the open slide and `Store.picked` is everything selected in the list. Setting `sel` to another slide selects only that one; the list goes through `select(_:all:)`.
- A slide's own border is `Slide.rim` and its own stacked gap is `Slide.seam`. Nil means it follows the post.
- See-through text is blended in sRGB by `lay`, the way the window shows it. Only partly see-through pixels go that way, or the rest would shift by a level.
- Undo and Redo in the Edit menu are macOS's own items. `UndoItems` answers `undo:`, `redo:` and `validateMenuItem:` for our window and its sheets. Don't replace them with SwiftUI buttons (never noticed when there was something to undo, so Command-Z did nothing) or add items by hand (SwiftUI rebuilds the menu and drops them). SwiftUI's window ignores a replaced `undoManager`. Click tests need their window in front, or plain clicks are ignored.
- AirDrop must be attached to the export page, not the main window, or it opens behind the page and the button seems dead (`Courier.front`).
- Undo does nothing while the mouse button is down, so tests that use it must wait for the button.
- macOS lets the app open photos in a OneDrive folder but not list the folder, while the command line can do both. Test file features by opening the app itself. `renamed()` tries the possible names directly for this reason.
- Every slider redraws only itself and the open slide until it is let go (`Store.sliding`). The slide list follows `calm`, which waits too. A slider whose value can change elsewhere needs `watch`. `WordsRow` is rebuilt only when its own text changes.
- `Knob` watches for changes and `Dial` is the slider itself, rebuilt only when what it shows differs. Without that split, every slider that watched the post was laid out again on each step, and text size fell from 120 to 95 fps.
- Text is redrawn at every step of its sliders, so `Store.sizing` has it drawn at standard sharpness until you stop. In full screen the sharper version took 2.25 times the pixels.
- `Wide` fills the display by resizing the normal window. macOS keeps titled windows below the notch, so it replaces `constrainFrameRect` for our window while the mode is on. macOS's own full screen leaves the notch strip black.
- GitHub's compiler gives up on long lines of mixed maths that build fine here. Check with `-Xfrontend -warn-long-expression-type-checking=250`.
- Measure frame rates as well as work per step: the averages looked better while two sliders had become slower.
- Moves, zooms and rotation don't rebuild the controls until they stop for 0.2 seconds (`Project.still`, `catchUp`).
- A rotated photo is worked out unrotated (`placement`), then turned around the middle of its frame, both in the window and in the export. `turned` in `Level.swift` rotates and resizes in one step. Unrotated photos still use Apple's resize, so old posts export unchanged.
- Core Image skips a trim to exactly the size a kernel was given, and the border vanished. Draw a little beyond, then trim.
- Auto level finds straight edges and trusts upright ones most. It measures the photo at five known tilts and says so when the answers disagree. Apple's `VNDetectHorizonRequest` often found nothing on real photos.
- Trim, Soften and Sky reach start a new mask at once, and only the newest setting is worked out while one is busy. Other changes wait 0.25 seconds.
- Never use the previews embedded in HEIC files: on macOS 27.3.1 they came out black or empty for X100VI photos. The photos themselves are fine.

## Keep it light

- `Store` is `@Observable`, so a view redraws only for what it reads. Read `st.look` for border settings and `st.panel` in the controls, not `st.p`, or every drag redraws them. `st.now` reads without watching.
- The app scene must not watch the store: that rebuilt the window and menus on every change.
- "No subject found" is remembered, and New post frees all masks.
- Idle use should stay at about 0% of a processor core: no timers, polling or background work while nothing changes.
- The slide list uses 640 px pictures. Only the 8 most recently used photos keep a large preview, and deleted photos are released.
- Core Image and Vision already use the GPU and Neural Engine. Export time is mostly opening HEIC files: rendering several slides at once only cut 2.8 s to 2.4 s for 13 pictures, so it stays one at a time.
- After the first mask is shown, zooming works out a new one only when movement stops for 0.25 seconds.
- The post is saved 0.6 seconds after the last change. A save file that cannot be read is kept as a copy, never overwritten.

## Known weak spots

- Thin masts and scaffolding against the sky are lost or keep a pale edge.
- In "all but the sky" mode, pale walls and roads can be mistaken for sky.
- The sky mask often leaves a band of sky above the horizon or some clouds in front of the text, and can find "sky" in a dark tunnel. Seen in several of 36 real photos at the default reach.
- Auto level gave an answer for 20 of 39 real photos. It declines most landscapes, and some buildings too.
- Loose, flyaway hair has not been tested.
- Not tested: a real Instagram upload, AirDrop through to a phone, and pinch or scroll zoom.

## Ideas discussed, not built

- Click to add or remove whole objects from a mask, using a model such as SAM 2. It needs an extra download. The brush for small fixes is built.
