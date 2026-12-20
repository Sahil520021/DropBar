# DropBar · Collect and move files

Extends [the original shelf](001-file-shelf.md). Collect files from several places, then transfer the selection together. Dropping on the notch, dragging out, copying, and removing from the shelf never relocate originals. Only an explicit Move and a chosen destination authorize changing paths.

1. Accept one or more regular local files by drag or picker. Append new files in order, deduplicate repeat paths and preserve existing items and selection on cancellation or failure. Select added files by default. Keep the single-file layout compact. For groups, show a bounded scrolling list, selection count, select all, individual removal and a compact hover summary.
2. Copy, Share, Reveal, outgoing drag and Move act on the indicated selection. Dragging an unselected file acts on just that file. Keep copy-only outgoing drags. Handle unavailable files without silently narrowing a batch.
3. Move opens a native folder chooser with an explicit Move button. Cancel has no effect. Validate sources again, refuse overwrite, name collisions and same-folder moves, and report failures. Follow moved files to their new URLs. A failed batch must never conceal partial progress.
4. Maintain pin, hover, keyboard, accessibility and reduced motion. Keep file access temporary and local. Test using synthetic data in isolated directories. Verify original paths and bytes, collisions, unavailable sources, mixed batches, export and cancellation. Run the owning guide’s regression and build checks.
