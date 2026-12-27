# Home regroup

Duplicates are grouped again only when something the groups are made from changed; a decision, a locality answer, words, tags or a check that answers what's already stored only redoes the totals. Full stop.

A photo edited since it was analysed (`signalsDone` = 0) is in no duplicate group until its new image is analysed. Full stop.

A delete queued from Duplicates or Similar shots stays queued only while its photo is in a group of that kind, and never for every photo of a group. Full stop.

A delete is planned with groups made from the Store as it is now, and a photo edited since it was analysed never counts as the copy that stays. Full stop.

Why: grouping reads every feature print (about 3 KB a photo) and used to run after any signal at all, so a launch where no photo changed paid for it up to four times. A sync that rewrites a row with the same values still counts as a change, so syncs must write only rows that differ (PR #19). A size isn't such an input: `CleanupSummary.make` puts the groups in order by the sizes of the moment. An edited photo keeps its old hash and print until then; grouped by them, the edit could be suggested for deletion as a copy of the unedited photo. A queued delete was a promise that another copy stays; when an edit breaks up the group, that promise is gone, so `HomeScan` takes the decision off (only decisions not applied yet, only in those two queues, only with groups that match the Store). The plan can't wait for that: it checks for itself (`CommitPlanner.load`, `HomeModel.groupsForDelete`, which throws rather than use old groups), or an edited keeper would let the last copy of the old picture go. A delete sheet that is already open keeps the plan it showed.

Guard tests: `HomeScanTests`, `EditedPhotoGroupingTests`, `UnqueueDuplicatesTests`, `QuietLaunchTests` (OverviewTests), `CommitQueueTests` (CommitTests), `EditedDuplicatePlanTests` (SquishTests), `GroupingChangesTests` (StoreTests), `UnchangedChecksTests` (SquishTests).
