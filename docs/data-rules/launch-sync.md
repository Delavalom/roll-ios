# Launch sync

**Rule:** a full sync writes only the rows that differ, and a photo whose edit date or pixel size changed is reset for a new analysis in the same transaction as its metadata, then loses its old vector. Full stop.

**Why:** without it, a photo edited while Roll was closed kept the old picture's search, text, tags and signals for good, and every cold launch rewrote the whole library and marked the search rows stale.

**Rows from before v13:** they have no stored edit date. The first sync that learns it resets the photo if it was edited after the older of Roll's stored reads (words, labels), once; otherwise the row counts as analysed as of its `modified`.

**Guard tests:** `LaunchSyncTests`, `LaunchSyncRaceTests` and `PastEditRepairTests` (IndexerTests), and `LibraryUpsertTests` (StoreTests).
