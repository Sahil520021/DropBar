# Create a copy or replace the original

Compress, Convert and Resize let the user choose between a new copy and replacing the original. Requested on 2026-12-27 as an exception to the copies-only rule. The costly mistake is losing an original, so it always goes to the Trash.

1. Offer **New copy** and **Replace original** under **Save as**. Start on New copy for every job and never remember Replace. Name the outcome on the main button. Offer no Replace on tools that combine, split or extract files.
2. Replace ignores **Save to** and uses each original’s own folder, including batches collected from several folders. Name what goes to the Trash in place of the destination.
3. Keep the exact name when the format is unchanged, treating jpg and jpeg as one format. Otherwise keep the base name and use the new extension. Number the result if another file has that name. Convert skips files that already have the chosen format, since encoding them again only loses quality, and says how many it left alone. Resize does the same for images already within the chosen size.
4. Refuse a locked or delete-protected file before starting. Produce and decode every output in a private folder beside its original before changing anything. Recheck each source just before its turn. Cancelling, a changed source or one unreadable image leaves all originals untouched.
5. Never overwrite or permanently delete. If the Trash or the rename fails, put the original back and name the file. Remove only the file DropBar published. A late failure can leave part of a batch replaced. Report the count and keep only the remaining files selected.
6. Keep the shelf row, its position and its selection, now pointing at the new file. See [versions](007-one-row-per-file.md) for rows that hold a copy. Refuse a different file that took the output’s place.
7. Carry over the creation date, permissions, access list and Finder tags. Camera metadata is dropped, as it is for copies. Say so beside the choice, because the original may not stay in the Trash.

Resized copies are always PNG. A resized replacement keeps its format, so Photo.jpg stays Photo.jpg. macOS can’t write WebP, so that becomes PNG. Replace needs hard links and exclusive renames, which ExFAT lacks. It stops there with the original in place.

## Verification

Run the [repository checks](../../AGENTS.md#build-and-verification). `ReplaceOriginalTests` uses a stand-in Trash. In a native run, use synthetic images to replace one file and a batch from two folders, then compare the trashed bytes with the source. Check a taken name, a read-only folder with retry, and that reopening a tool returns to New copy.
