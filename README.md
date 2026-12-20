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
- Drag files toward the top center or use **Choose files**. Drop again or click **+** to append. Adding the same path again selects it without creating another row. A batch containing an unsupported item is rejected together.
- Click the tray icon in the menu bar or press Control–Option–Command–D to toggle the shelf. The menu bar remains available if the shortcut is taken. Right-click the tray icon to quit.
- Pin the shelf to keep it open when changing apps. Escape hides it. A hidden shelf keeps its files.
- New files start selected. Click a row or its checkmark to toggle it. Use **Select all** or Command–A to select everything. Scroll to see more than three rows.
- Drag a selected file to copy the group. Dragging an unselected file picks only that file. **Copy** places the selected references on the clipboard, **Share** opens the system picker and **Reveal** shows the selection in Finder.
- **Move…** opens a destination picker. Confirm with **Move** to relocate the selected originals to a local folder on the same volume. Cancel leaves files in place. DropBar checks for missing files and name conflicts and never overwrites existing files. A late failure can move part of the group. DropBar reports the count and follows the moved files to their new locations. Unfinished items remain selected for retry.
- With the shelf focused, use Command–O to choose a file, Command–C to copy, Command–R to reveal and Command–P to pin. Command–W hides the shelf. Command–Q quits.
- The × button forgets one file. **Clear Shelf** forgets all references. Neither deletes files. If it has been moved or replaced on disk, locate the file again or remove the old reference.

## Scope and privacy

DropBar holds regular local files by reference for the current session. Keep the original available. Folders, aliases, symbolic links and cloud placeholders are unsupported. Preview generation is bounded and may fall back to a type icon. DropBar has no file history and does not upload files. Copy uses the system clipboard, which can retain the reference after DropBar quits. Sharing or dragging transfers the file to your chosen destination.

See the [original shelf](docs/features/001-file-shelf.md) and [multi-file and Move brief](docs/features/002-multi-file.md) for the behavior and manual test matrix.

## Distribution

Every merge to main runs the [release workflow](docs/features/003-github-releases.md). To test packaging locally, run `./scripts/dmg.sh 0.1.0 1`. The image and checksum appear in `dist/`. The app and source are available under the [MIT license](LICENSE).
