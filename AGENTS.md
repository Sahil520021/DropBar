# DropBar engineering guide

In the trusted Shiftora workspace, read and follow the workspace root `AGENTS.md` first. For a linked worktree, use the parent of the primary checkout. Standalone clones can use this product guide independently.

## macOS only

Read the [file shelf brief](docs/features/001-file-shelf.md), [multi-file and Move update](docs/features/002-multi-file.md), [contextual actions](docs/features/004-contextual-actions.md), [smart compression](docs/features/005-smart-compression.md), [replacing originals](docs/features/006-replace-original.md) and [one row per file](docs/features/007-one-row-per-file.md). Originals change only through an explicit Move to a confirmed destination or an explicit Replace, which uses the Trash. Never overwrite or permanently delete one. Use SwiftUI for shelf content, commands and settings. Use AppKit for display geometry, panel lifecycle, drag destinations and pasteboard integration. Keep the shelf model independent of the window. Accept only explicit user transfers. Do not scan the clipboard.

Separate file-reference handling and tests from the panel and view code. Check an actual Finder drag in both directions, keyboard retrieval, cancellation, unavailable files, wake, full screen, display changes and simultaneous use with TinyMonitor. Verify no permanent overlay intercepts title bars. Measure idle activity.

## Build and verification

Use Swift Package Manager. From this checkout run `./scripts/package.sh test`, then `./scripts/build.sh` to compile and ad-hoc sign the app. Launch `open build/DropBar.app` for native checks. Use synthetic files and separate source and destination directories. Check source bytes, preserve the user's clipboard and avoid changing system permissions. See the [controls](README.md#controls).

## GitHub releases

Read [the distribution guide](docs/features/003-github-releases.md) for release changes. Every main merge automatically publishes a verified free DMG. Check the tag, public download and checksum against the merge SHA.
