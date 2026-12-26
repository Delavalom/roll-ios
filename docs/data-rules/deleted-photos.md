# Deleted photos

**Rule:** 30 days after a photo leaves the library, the next full sync clears everything Roll stored about it, and a photo that comes back later is analysed again. Full stop.

**Why:** Roll kept the place, dates, fingerprint and scores of every deleted photo for good, in a file that goes into backups, and the privacy policy didn't say so.

**What stays:** the row and its rowid (living albums compare rowids, so none may be reused), `id`, `mediaType`, `deleted`, `deletedAt`, `embedded` (finds a vector that is still to be removed), the person's decisions, and which squish made which copy with both file sizes. An open squish is never touched. No VACUUM: SQLite may renumber rowids.

**Guard tests:** `ForgetGonePhotosTests` (StoreTests; `everyAssetColumnIsEitherClearedOrKeptOnPurpose` fails when a new `asset` column is in neither list of `Repositories+Forget.swift`) and `ForgetOnSyncTests` (IndexerTests).
