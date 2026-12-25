# Photo Borders: notes for Claude

A native Mac app that makes bordered Instagram posts from full-size photos. See README.md for features and the file list.

## Rules

- Photo quality comes first. Export from the full-size original, resize once, and never pass through a lossy intermediate file. Smaller copies are for the on-screen preview only.
- Original photos are only read. Never edit, move or rename them.
- Never commit photos or example pictures. `Examples/` and the built app are in `.gitignore`.
- Borders must be exactly even. Cropping and zooming must never change them. A swipe pair has no border at the join.
- Text goes behind the subject by default.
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

The test programs used so far were temporary and are not in this repository. They checked that:

- every border pixel is right, and the two swipe halves join exactly
- text with zero opacity leaves the photo unchanged (within 1/255)
- all five shapes at all three widths export at the right size
- photos, boxes, cut-outs and text can be dragged
- switching layouts never loses a photo
- each slider's reset button works

Look at the exported pictures as well as running checks.

## What was learned

- Instagram's help page gives 1080 px as the maximum width, and 3:4 to 1.91:1 as the supported shapes. It does not cover Stories; 1080 x 1920 is the usual size.
- JPEG 95% was measurably worse than 100%, so 100% is the default.
- Apple's subject detector works on a small copy of about 512 px. The app runs it twice, on the whole photo and then on just the subject, and refines the edge against the full-size photo.
- The detector finds no subject in skylines, so there is a separate sky mask. Its detection size is 900 px on purpose: 1600 px let the sky leak into towers. The default sky reach is 0.4, because 0.5 ate into grey towers.
- For text behind a subject, scale only the mask and reuse the photo pixels already rendered. Scaling a cut-out separately changed the edges.
- A file picker cannot open at a Finder tag or a smart folder. The app opens it at a folder of links to the red-tagged photos (`Red photos` in the saved data folder), rebuilt on each click, and always loads the originals.

## Known weak spots

- Thin masts and scaffolding against the sky are lost or keep a pale edge.
- In "all but the sky" mode, pale walls and roads can be mistaken for sky.
- Loose, flyaway hair has not been tested.
- Not tested: a real Instagram upload, AirDrop through to a phone (its window opens with every slide), and pinch or scroll zoom.

## Ideas discussed, not built

- Click to add or remove objects from a mask, using a model such as SAM 2, with a small brush for fixes. It needs an extra download.
