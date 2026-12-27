# Pick to delete

How each cleanup marks many photos at once. Every flow ends in the same last check (`CommitSheet`), then the iOS prompt.

| Screen | How it picks | Starts with | Code |
| --- | --- | --- | --- |
| Duplicates | All sets on one page, tap a copy to keep it too | Every extra copy marked | `SetsModel`, `SetPicks` |
| Similar shots | Pick a day; the best shot of each set stays | Nothing | `SetsModel`, `SetPicks` |
| Screenshots | Grid by month: tap, drag, a month, all | Nothing | `PickGridView`, `PhotoSection` |
| Blurry | One at a time; says when a sharper photo from the same minute exists | Nothing | `SwipeReviewView`, `SharperShots` |
| Squish | Choose videos, see about how big they are now and after | Items on this iPhone (iCloud ones only after a tap) | `SquishModel` |
| Search answer, pile | "Pick to delete" opens the grid | Nothing | `PickGridView`, `GridSelection` |
| Clean up (Home) | A checklist of kinds, look inside each, one delete | Duplicates and screenshots over a year old | `CleanUpView`, `CleanUpKind` |

- Picks travel to the last check in the hidden `__picks__` swipefile (`PicksQueue`), emptied when the check closes and at
  launch. Screens hand them over with `lastCheck(_:app:deleted:)`.
- `DuplicateReview` stores what the user kept, under `__duplicates__` and `__similar__`.
- `CommitPlanner.load` reads the queues and each set's kept shots from the Store. One live shot of every set stays
  (docs/data-rules/last-copy.md).
- `PickBar` says how many free cleanups are left (docs/data-rules/free-limit.md). Unlocking Roll Pro from the done screen
  plans what was held back right there.
- "Try with 10 first" shows for more than 20 photos (`CommitPlan.trial`). `DeleteSummary` has the last check's words.
- Clean up's old screenshots and very blurry photos never include one kept month by month or on On this day either
  (`KeptPhotos.loadForMarking`). Sets don't look at keeps from other piles: an extra copy can go because another stays.
- A photo kept in the Screenshots or Blurry pile isn't in that kind's grid or on the checklist, and a photo edited since it
  was analysed is in no set. The last check makes the sets again,
  so one edited after it was marked stays (`CommitPlanner.load(copies:)`).
- Private piles and Blurry have no grid.
- A pile or a grid opened while photos are still being read says so and fills up as they are (`libraryChanged`). A grid with
  photos in it stays as it is.
- A favorite the user marks by hand stays marked on that visit; the next one starts with it staying.

Tests: `PicksQueueTests`, `DeleteSummaryTests`, `CommitQueueTests` (CommitTests), `SetPicksTests` (OverviewTests),
`FindSelectionTests` (RankingTests), and `PickFlowTests` (UI, simulator only: it deletes; `-UITestUnlockPro` lifts the
free limit), and `PickLimitFlowTests` with the limit on.
