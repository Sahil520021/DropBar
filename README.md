# DropBar

Collect local files from several folders in a temporary macOS shelf. Drag them together into another app, copy their references, or move the originals to a folder you choose.

## Download

**[Download DropBar.dmg](https://github.com/Sahil520021/DropBar/releases/latest/download/DropBar.dmg)** · [Releases](https://github.com/Sahil520021/DropBar/releases) · [SHA-256](https://github.com/Sahil520021/DropBar/releases/latest/download/DropBar.dmg.sha256)

Requires macOS 14 or newer on Apple Silicon or Intel. Open the DMG, drag DropBar into Applications and launch it. Look for the tray icon in the menu bar. Xcode is only needed to build from source.

This build uses a local ad-hoc signature and has no Apple notarization. macOS may block it on first launch. Review [Apple’s guidance](https://support.apple.com/en-us/102445) before deciding whether to open it. To verify the download, save both release files in the same directory and run `shasum -a 256 -c DropBar.dmg.sha256` there.

## Run locally

With macOS 14 or later and Xcode 16 or later selected, run these commands in this folder.

```sh
./scripts/package.sh test
./scripts/build.sh
open build/DropBar.app
```

The build script creates a local ad-hoc signed app. To debug, open Package.swift in Xcode or run `./scripts/build.sh debug`. Quit the running copy before rebuilding. No external packages, account, server or installer are required.

## Controls

- Hover over the camera notch for a compact preview. Move away to dismiss or click to open. On a display without a notch use the tray icon or the shortcut.
- Drag files toward the top center or use **Choose files**. Drop again, or choose **Add Files** in the gear menu, to append. Adding the same path again selects it without creating another row. A batch containing an unsupported item is rejected together.
- Click the tray icon in the menu bar or press Control–Option–Command–D to toggle the shelf. The menu bar remains available if the shortcut is taken. Right-click the tray icon to quit.
- Choose **Pin Open** in the gear menu, or press Command–P, to keep the shelf open when changing apps. Click the pin in the header to unpin. Escape hides the shelf. A hidden shelf keeps its files.
- New files start selected. Click a row to select it, Command–click to add or remove one, and Shift–click to extend. Command–A selects everything. Scroll to see more than five rows. With the keyboard, Tab to a row, then use the arrow keys, Space to toggle and Delete to remove it from the shelf.
- Drag a selected file to copy the group. Dragging an unselected file picks only that file. In the **…** menu, **Copy** places the selected references on the clipboard, **Share** opens the system picker and **Reveal** shows the selection in Finder.
- **Move…** opens a destination picker. Confirm with **Move** to relocate the selected originals to a local folder on the same volume. Cancel leaves files in place. DropBar checks for missing files and name conflicts and never overwrites existing files. A late failure can move part of the group. DropBar reports the count and follows the moved files to their new locations. Unfinished items remain selected for retry.
- With the shelf focused, use Command–O to choose a file, Command–C to copy, Command–R to reveal and Command–P to pin. Command–W hides the shelf. Command–Q quits.
- Point at a row and click × to forget it, or Control–click the row. **Clear Shelf** in the gear menu forgets all references. Neither deletes files. If it has been moved or replaced on disk, locate the file again or remove the old reference.

## Contextual file actions

Drop files onto the large **Add to shelf** area to collect them. The three smaller targets open the suggested tool, Share or Move for the incoming files only. Releasing over Move still requires a destination. On the shelf, select one or more files. The bottom row changes with the selection. Use **…** for remaining file actions, including transfer commands.

| Selection | Available processing |
| --- | --- |
| Still JPEG, PNG, HEIC/HEIF, TIFF, BMP or WebP | Compress to JPEG, convert to JPEG/PNG/HEIC, resize proportionally to PNG, make a PDF |
| One PDF | Shrink a scanned PDF or export each page to PNG |
| Multiple PDFs | Merge in shelf order |
| MOV, MP4 or M4V | Compress to a smaller MP4, convert to MP4 when needed, extract M4A audio |
| WAV, AIFF, CAF or MP3 | Convert to M4A |
| Any supported local files, including mixed selections | Create a ZIP |

Click the folder name to change the destination. By default DropBar saves beside the first selected file. It numbers naming conflicts and puts multiple outputs into a new folder. The new files are selected for dragging. The back arrow or Escape returns to the shelf.

A converted, compressed or resized copy takes over the row of the file it came from and shows how the size compares. Click **Original** to see the earlier version, then drag, use or remove it. Removing a closed row removes the file and its copies from the shelf, not from your disk. ZIPs, combined PDFs, exported pages and extracted audio get rows of their own. Use the cancel control during processing. Some native encoders finish the current step before cancellation.

Compress, Convert and Resize also offer **Replace original**. The choice starts on **New copy** every time you open a tool. Replace puts each result in its original’s folder and moves the original to the Trash, where you can recover it until the Trash is emptied. The name stays the same unless the format changes, so converting Photo.jpg to PNG leaves Photo.png. If another file already has that name, DropBar numbers the new one. The shelf row switches to the new file. Convert leaves files that already have the chosen format alone, and Resize leaves images that already fit. Resizing keeps the original format when replacing, except WebP, which becomes PNG.

DropBar finishes and checks every result before it touches an original. A failed or cancelled job leaves the originals in place. If a later file in a batch can’t be replaced, DropBar reports the count and keeps the rest selected for retry. New files keep the original’s creation date, permissions and Finder tags but not camera details such as the date taken and location. Replace doesn’t work on ExFAT drives. Save a copy to a folder on your Mac instead.

**Smart Compression** is on by default for images. Choose **Reduce by** for a percentage or **File size limit** for KB or MB. A 30% reduction targets at most 70% of the original bytes. DropBar tries the original resolution first, then tests smaller dimensions when a full-size JPEG would require heavy compression. It never crops or enlarges an image.

Turn on **Keep original dimensions** when the pixel count matters. If the target cannot be met, **Use Smart Compression** lets DropBar try resizing without changing your target. Check the dimensions and savings before saving. The quality number is a JPEG encoder setting. For a single image, **Compare** lets you inspect the result with a draggable divider, arrow keys and center zoom.

Batch targets apply to each file. Files that already fit a typed limit are skipped. The summary covers the files that will be saved. DropBar checks each output against the byte limit before saving the group. No file is saved or replaced until you confirm.

PDF and ZIP estimates sample the source. Video estimates come from the system encoder when available. The saved result uses measured byte counts.

JPEG replaces transparency with white. Resize never upscales. Shrink PDF is intended for scans and flattens each page into an image, losing text search, forms and links in the copy. Video compression may lower resolution. Images, PDFs and videos that would grow under compression are rejected. ZIP archives can be larger than their inputs.

## Mac controls

Open the gear menu and choose **Preferences** to adjust hover timing, reduce motion, pick a keyboard shortcut, enable launch at login, or enable **Shake while dragging**. When enabled, shake a dragged file horizontally to summon the shelf at the pointer on the current display. The standard top-edge target works without a notch. The app also provides **Add to DropBar** through macOS Services for file selections.

## Scope and privacy

DropBar holds regular local files by reference for the current session. Keep the original available. Folders, aliases, symbolic links and cloud placeholders are unsupported. Preview generation is bounded and may fall back to a type icon. DropBar has no file history and does not upload files. Copy uses the system clipboard, which can retain the reference after DropBar quits. Sharing or dragging transfers the file to your chosen destination.

See the [original shelf](docs/features/001-file-shelf.md), [multi-file and Move brief](docs/features/002-multi-file.md), [contextual actions](docs/features/004-contextual-actions.md), [smart compression](docs/features/005-smart-compression.md), [replacing originals](docs/features/006-replace-original.md) and [one row per file](docs/features/007-one-row-per-file.md) for the behavior and manual test matrix.

## Distribution

Every merge to main runs the [release workflow](docs/features/003-github-releases.md). To test packaging locally, run `./scripts/dmg.sh 0.1.0 1`. The image and checksum appear in `dist/`. The app and source are available under the [MIT license](LICENSE).
