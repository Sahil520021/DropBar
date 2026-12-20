# DropBar · Hold and retrieve a file

The [multi-file update](002-multi-file.md) supersedes the original single-file and replacement rules.

**Original design** — Move a file between two windows without keeping both open or changing the original. The first release holds one local file at a time. Multiple items, conversions, sync and persistent history can follow.

## Acceptance criteria

1. Drag a supported file from Finder toward the top center of the active display. Reveal a compact shelf around the physical cutout or beneath the menu bar on a display without one. Keep buttons clear of the cutout. Leave ordinary menu and window gestures alone.
2. Release over the shelf to keep a temporary reference and show the thumbnail, filename and size. Show dimensions when available. Never move the source. Escape or leaving the target before dropping cancels. Preserve a held item when a replacement is cancelled or invalid.
3. Reopen from the menu bar or keyboard. Provide a file picker alternative to dragging. Pin keeps the panel visible until unpinned. Closing the panel preserves the reference for this session.
4. Drag out to a compatible destination. Offer copy semantics only. Copy places the file reference on the pasteboard, Share opens the system picker and Reveal locates it in Finder. Keep the item available after an interrupted drop.
5. Remove clears only the reference. If the source disappears or access expires, offer to locate it again or remove it. On quit discard references, thumbnail caches and outstanding access. No login, file upload or saved history.
6. Use a short reversible reveal and stable hit targets. Reduced motion shows the final position immediately. Provide keyboard focus, VoiceOver names and an accessible action for each icon.

7. Start collapsed. After a brief hover over the physical notch, show a small preview with an instruction or the held file name and available actions. Moving away dismisses the preview. Click to open the full shelf. Dragging bypasses the preview. Keep the panel pinned when requested. Preserve the keyboard and menu bar paths on every display.

## Implementation and checks

Test add, reject, replace, cancel and remove with temporary fixtures. Check the original file path and bytes after each operation. Drag into Finder and an attachment target, test keyboard-only use and switch screens while open. Verify a non-notched display, a built-in cutout, full screen and TinyMonitor coexistence.

The largest risk is the panel intercepting unrelated gestures. If the edge target fails, retain the menu bar and keyboard path. Do not enable broad input monitoring as a shortcut.
