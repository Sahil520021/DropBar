# Contextual actions

Use the current selection to determine what can run. [One row per file](007-one-row-per-file.md) describes the current layout. Preserve the existing shelf, shortcuts, pin and explicit Move workflow.

1. Offer one compact action strip. Surface image compression, format conversion and proportional resize, PDF merge or page export, video and audio actions, and ZIP for general selections. Keep the transfer commands accessible. Show only actions that apply to the whole selection.
2. Support dropping onto a dedicated action, including Share and Move, as an alternative to simply collecting files. Never act on previously held files when choosing a direct drop action. Always require an explicit folder choice for Move.
3. Write new local files and preserve originals unless the user chooses [Replace](006-replace-original.md). Use bounded processing off the main thread, cancellation, honest progress and clear recoverable errors. Select new outputs on success for immediate dragging. Permit comparing a single compressed image with its source. Keep the entire More button clickable.
4. Show the selection count beside the actions, respect reduced motion, support keyboard interaction, and use the display where interaction began. Keep optional features out of the main controls.
5. Verify synthetic inputs and resulting files independently, including bad data, cancellation, mixed selections and name conflicts. Run the regression suite and a native build.

6. Estimate compressed output and absolute and percentage savings before export. For JPEG, default to a percentage reduction, offer an exact size limit as an alternative, and display the encoder quality secondarily. Recalculate on target changes, allow single-file comparison before saving, and check actual bytes against the cap on export. Report measured sizes afterward. Never promise savings for a larger result. Sampling must be labelled approximate.
7. Keep processing local. Default to the first input’s folder and allow a different location. Publish only completed outputs. Respect original names and avoid overwriting other files. Restrict scanned PDF compression to an explicit action that explains flattening.
8. Opt-in shake-to-summon, hover timing, reduced motion, shortcut presets and login registration belong in Preferences. Keep the existing screen-edge and keyboard alternatives. Finder integration uses a local Services command. Test with synthetic selections without changing the user’s login items.

## Verification

Use the [repository checks](../../AGENTS.md#build-and-verification). For release packaging run `./scripts/dmg.sh 0.1.0 1` with sample version numbers. Test output size and decoding, cancelled jobs, selection changes, conflicting filenames and unchanged originals. Manually compare the estimate with actual bytes and try dragging the comparison divider.
