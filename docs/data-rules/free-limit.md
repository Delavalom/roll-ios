# Free limit

Nobody works past the free limit without being told first: the card stack says how many free cleanups are left from the first card, and says so when none are; after a run, the done screen says what the limit held back. Full stop.

Why: someone could swipe 200 photos away, read only on the last screen that 150 needed Roll Pro, and then see "Deleted 50" as if the rest had been skipped. Being stopped at the last step is a common complaint about other cleaner apps.

The number on the stack is counted the way `CommitPlanner` charges: one per photo, deletes and squishes only, all piles together. It can be a photo or two higher than what the review holds back when the last shot of a set is kept.

A new screen that marks photos for a delete or a squish shows the same line (`FreeQuota.allowance`).

Guard tests: `FreeAllowanceTests` (CommitTests), `FreeLimitFlowTests` (UITests).
