# One size

A photo or video has one size, `asset.estBytes`, and every screen, plan and total reads it. Once Roll has read the file, that is the file's size, and no sync, type lookup or edit puts a guess back. Full stop.

Why: Squish's probe kept the size it read to itself. A one-minute video whose file is 150 MB was "about 75 MB" on Home, on its card, on the delete sheet and in "cleared so far", while squishing it "saves about 117 MB". A squished copy was guessed too, at more than twice its size.

How a size becomes the file's (`asset.fileBytes` says it is; `Store/Repositories+FileSize.swift`):

- **Big videos on this iPhone:** read with the format probe, also the ones Squish refuses (Dolby Vision). The rest (slow motion, not worth squishing, passed without a size) are read at the end of the same checks, for their size only (`SquishFormatScreen.sizeTheRest`).
- **Copies a squish made:** from the squish journal.
- **Everything else** is a guess from `SizeEstimator`: every other photo, videos guessed at 50 MB or less, and anything only in iCloud.

A new place that reads a file's size stores it with `recordFileBytes`; it never keeps its own.

Guard tests: `OneSizeTests` and `theOtherBigVideosSizesComeAfterTheFormats` (SquishTests), `aFilesSizeReordersTheGroupsWithoutRegrouping` (OverviewTests).
