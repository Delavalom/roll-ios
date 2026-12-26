# Launch sync

**Rule:** a full sync writes only the rows that differ, and a photo whose edit date or pixel size changed is reset for a new analysis in the same transaction as its metadata, then loses its old vector. Full stop.

**Why:** without it, a photo edited while Roll was closed kept the old picture's search, text, tags and signals for good, and every cold launch rewrote the whole library and marked the search rows stale.

**Guard tests:** `LaunchSyncTests` and `LaunchSyncRaceTests` (IndexerTests), and `LibraryUpsertTests` (StoreTests).
