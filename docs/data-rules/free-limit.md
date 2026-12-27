# Free limit

Nobody works past the free limit without being told first: the card stack says how many free cleanups are left from the first card, every pick-to-delete screen (`PickBar`) and Squish say it above their button, and all of them say so when none are left; after a run, the sheet says what the limit held back. Full stop.

Why: someone could swipe 200 photos away, read only on the last screen that 150 needed Roll Pro, and then see "Deleted 50" as if the rest had been skipped. Being stopped at the last step is a common complaint about other cleaner apps.

The number on the stack is counted the way `CommitPlanner` charges: one per photo, deletes and squishes only, all piles together. It can be a photo or two higher than what the review holds back when the last shot of a set is kept.

A new screen that marks photos for a delete or a squish shows the same line (`FreeLimitLine`; `PickBar` has it built in). A screen opened from a list only to look through and change that list's picks (a day of Similar shots, a kind on Clean up) leaves it to the list. And a hidden queue that lives only while a sheet is open goes in `SheetQueues`.

Guard tests: `FreeAllowanceTests` (CommitTests), `FreeLimitFlowTests` and `PickLimitFlowTests` (UITests).
