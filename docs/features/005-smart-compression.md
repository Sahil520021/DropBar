# Smart image compression

1. Default to automatic JPEG fitting. Honor the percentage or per-file KB/MB cap and avoid enlarging an input. Prefer full resolution at reasonable quality, then trade some pixels for detail. Never upscale, crop, or change aspect ratio. Preserve orientation and the existing white JPEG matte.
2. A single Keep original dimensions switch must force the previous fixed-size algorithm. Changing the switch must invalidate stale previews and export plans. Retain the target during toggling.
3. Show the actual output dimensions, byte savings and secondary JPEG quality before saving. Show the count of resized files for batches. Allow a direct return to automatic mode when fixed dimensions prevent fitting.
4. Preserve original bytes unless the user chooses [Replace](006-replace-original.md), compare before saving, and reproduce the measured result on export, including rotated and mixed-size batches. Never exceed the cap. Allow cancellation and reject stale files.
5. Verify with synthetic fixtures, a representative screenshot in memory, a native runtime check and SwiftPM regression suite.
