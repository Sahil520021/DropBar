# One row per file

The panel had too many boxes, and compressing one photo produced two entries. shiftora chose this direction on 2026-12-27. It changes the layout of the [shelf](002-multi-file.md) and [tools](004-contextual-actions.md), not what they do to files.

1. **Header.** Show the wordmark on the left and the gear on the right, and leave the middle clear for the camera cutout. Add Files and Pin Open live in the gear menu with Command–O and Command–P. A pin appears in the header only while pinned. Click it to unpin. Tool names in the header are short enough to end before the cutout, so Extract audio reads Extract there and in full on its button.
2. **One file.** Show a large thumbnail, the name and the size, then a hairline and plain actions. No cards. Show the pixel size and path in the tooltip.
3. **Versions.** A copy made by Compress, Convert, Resize, Shrink PDF, Shrink video, To MP4 or To M4A takes over its source’s row. Show the new file’s real name and its measured size against the original, such as “75% smaller, now 1.2 MB”. Say larger or same size when that is true. **Original** opens the earlier versions below the row, where each can be dragged, used or removed. A faint second thumbnail hints at them. Later copies stack up, and the control then counts them. A different file located or dropped in place of one version gets its own row. ZIPs, PDFs made from images or other PDFs, exported pages and extracted audio get rows of their own.
4. **What a row acts on.** Dragging, tools and Select All use the newest version. A hidden version is never selected. Closing the row moves the selection to the version still showing. Adding a hidden original again opens its row.
5. **Removing.** The × appears on hover and keyboard focus. A closed row goes with its earlier versions. In an open row each version goes on its own, and so does a missing copy. Without the original there is nothing to compare, so the row shows a plain size. Files on disk stay.
6. **Replace.** The row shows the resulting file, as in [Replace](006-replace-original.md). If the replaced file was itself a copy, the original stays under its row and the tool says **Replace copy**. Replacing an original that has copies gives it a row of its own, because the copies came from a file that is gone.
7. **Several files.** Use compact rows and show five and a half when there are more, so the list looks scrollable. Click selects one, Command–click toggles, Shift–click extends and Command–A selects all. Selected rows are tinted, with a checkmark as well when Differentiate Without Color is on. The count sits beside the actions, and a third long action moves into the menu. Returning from a tool keeps the selection in view. Show the folder when two files share a name.
8. **Tools.** The header becomes a back control with the tool’s name. Below it, name the file, then use one labelled line per choice and the accent color for what is chosen. The footer holds the destination on the left and one button that says what it will do. Under Replace, the destination gives way to what goes to the Trash and what is lost.
9. **Warnings.** Mention transparency only when a source has an alpha channel. Keep the scanned PDF, softening, already done and error messages. The panel grows for them instead of reserving an empty line.

## Keyboard and VoiceOver

Tab reaches the rows. Up and Down move the selection, Shift extends it, Space toggles, Right and Left open and close earlier versions, and Delete removes the row from the shelf. Clicking never leaves a focus ring behind. VoiceOver reads each file’s name, size or change, and whether it is selected. Activating a row toggles it, and Remove is an action on every row.

## Verification

Run the [repository checks](../../AGENTS.md#build-and-verification). `FileRowTests` covers versions, selection, removal and wording. In a native run, check one file, a copy, a copy of a copy, replacing each, four files with two selected, seven files, long and duplicate names, a missing file, a failed job and its retry, and dropping onto a tool.
