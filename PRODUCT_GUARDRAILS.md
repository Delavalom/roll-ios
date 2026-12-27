# Roll product guardrails

One page on what Roll does and doesn't do. Marketing can be as playful as it likes; the product follows this page.
Every line here comes from the code or an accepted doc (sources in brackets). If the code changes, update this page
in the same PR. If a growth idea needs one of these lines to change, the founder decides first.

Roll is a photo cleanup tool. It helps you find what you don't need and you decide what goes. It's not a companion,
a feed or a backup service.

## Roll does

- **Analyze photos on the iPhone only.** EmbeddingGemma runs on the Neural Engine, plus Apple's on-device Vision and
  Sensitive Content Analysis. [AGENTS.md Rules, docs/legal/privacy-policy.md]
- **Ask before anything changes.** Swipes only queue a decision, and Undo takes the last one back. Nothing
  happens to the library until Review & apply. iOS then shows its own delete confirmation, and if you tap Don't
  Allow, nothing is deleted. [SwipeReviewView, CommitSheet, ReplaceFlow]
- **Mark for you only where it's safe, and say so.** Duplicates opens with every extra copy marked, and Clean up with
  duplicates and screenshots over a year old ticked, never a favorite. Everywhere else nothing is picked until you
  pick it. Marks are only marks: the last check says how many, what stays and how iOS asks, and you can delete 10
  first and look before the rest. [SetPicks, CleanUpKind, PickGridModel, CommitSheet]
- **Keep deletes recoverable.** Deleted items go to Recently Deleted for 30 days, and the app says so. Space is
  freed only once that is emptied. [CommitSheet, ReplaceFlow.swift]
- **Forget deleted photos.** 30 days after a photo leaves the library, the next full sync clears everything Roll stored
  about it except its identifier, its kind, the day it went, the decisions and the squish record.
  [docs/data-rules/deleted-photos.md]
- **Download from iCloud only in these cases**, always from the person's own library, after checking for Wi-Fi
  (or a cable; Low Data Mode doesn't stop the ones marked *):
  1. *A swipe card (the top one and the next three) with no image at all on the iPhone. No opt-in.
     [Library/CardImage.swift `CardImageRequest.card`, Features/Swipefiles/CardImages.swift]
  2. *A photo opened full screen, from a pile or from Ask, when the local image is under 1,000 px. No opt-in.
     [`CardImageRequest.fullScreen`, Features/Swipefiles/CardView.swift `FullScreenPhoto`]
  3. "Improve with iCloud originals", off by default, only while charging: photos analyzed from a small preview, then
     words not read yet. [AppModel+Checks.swift `refreshUpgrade`, Indexer, TextIndexer]
  4. *Squish with "Allow iCloud downloads (Wi-Fi)" on, off by default. Wi-Fi is checked when the run is prepared, not
     again per item, so a run that leaves Wi-Fi goes on over mobile data. [SquishModel, Squish/ReplaceFlow.swift]
  5. *"Make a video", which ships off. [Shared/Features.swift, Features/Memories/PhotoKitReelSource.swift]

  A new path is added here and to the privacy policy in the same PR.
- **Keep one shot of each duplicate group.** The commit planner drops a delete that would remove every shot in a
  group. [Commit/CommitPlanner.swift `protecting:`]
- **Squish safely.** A smaller copy is verified before its original is touched. The copy keeps the date, location,
  favorite, hidden state and albums. The original goes to Recently Deleted. An interrupted squish is journaled and
  finished or undone from Home. The confirm sheet lists what can't be carried over. [spec §8, Squish/ReplaceFlow.swift]
- **Lock the Private pile** behind Face ID or the passcode, and hide app thumbnails in the app
  switcher. [spec §13, SwipefileListModel, PrivacyOverlay]
- **Find photos and make albums, asking first.** Ask Roll finds a trip or an activity; "Make album" shows a grid
  to pick from and adds only what's picked, through the same commit path as cleanup. A kept-updated ("living")
  album only offers new matches on Home; nothing is added without a tap. [Features/Find, Commit/AlbumQueue.swift]
- **Bring back this day.** "On this day" on Home deals the photos taken on today's date in earlier years, through the same
  swipe, queue and Review & apply as any pile. Its streak is a plain count of days: no reminder, no countdown, no "don't
  lose it", and a day with no photos to swipe doesn't break it (after 60 such days in a row it starts again). [founder 2026-12-26, Overview/OnThisDay.swift, OnThisDay/ThisDay.swift]
- **Show only favorites on the Home Screen.** The widget's picture is a photo the person marked as a favorite, or there
  is no picture. iOS can only say a photo is sensitive when that warning is turned on, so an unflagged photo proves
  nothing. A small copy sits in Roll's shared folder on the iPhone while a widget is installed, and goes when it's
  removed. [OnThisDay.pick, OnThisDayModel]
- **Give the first 50 applied items for free**, counted only after a change succeeds. A declined system prompt
  costs nothing. Album adds are free (`FreeQuota.countsAlbumAdds` false, founder 2026-11-16): adding to an album
  frees no space, and one trip album would otherwise use up the free tier. Deletes and squishes count. The card
  stack says how many are left before anyone swipes past them, and the done screen says what the limit held back.
  [ADR-0003, FreeQuota, docs/data-rules/free-limit.md]
- **Ask for a rating rarely.** iOS's own prompt, only on the done screen of a cleanup that worked (10 items or more,
  nothing failed, no Roll Pro notice), once per version and at most every 120 days. Never in onboarding, and never
  "are you happy?" first. [founder 2026-12-26, Overview/RatingAsk.swift]
- **Say sizes as "about X"**, for photos and videos only, and say which bytes they count. What Roll offers to free is
  only what's on this iPhone; originals in iCloud and ones not checked yet are named apart, and "in iCloud" is said
  only of originals that were checked. The paywall repeats the taste scan's or Home's own number, never a new one.
  [ADR-0002, docs/data-rules/home-card-sizes.md, Overview/SizeWording.swift, TasteScanModel, Overview/PaywallPitch.swift]
- **Show one total of what was cleared**, on Home: deletes at their estimated size and squishes at what they saved,
  added only after a change succeeds, with the part that wasn't known to be on this iPhone named apart. Cleanups
  from before the total existed aren't in it. [Store/Repositories+Cleared.swift, `SizeWording.clearedSoFar`]
- **Month by month** goes through the whole library in piles that end. A month is done once each photo was decided, and
  stays done; nothing expires, and what's queued survives closing the app. [Overview/Months.swift, Features/Months]
- **Charge once.** Roll Pro is a one-time purchase: pay once, keep it, restore it with the same Apple Account. No
  subscription, nothing renews. [founder decision 2026-11-10; the one-time paywall change]

## Roll doesn't

- **Upload photos, videos, thumbnails, embeddings or the words you type.** It has no server of its own.
- **Make network calls except two:** the model download from Hugging Face and RevenueCat for the Roll Pro purchase.
  [AGENTS.md Rules] (iCloud downloads are made by Apple's Photos framework, only in the cases listed above.)
- **Run analytics, ads or tracking SDKs, or have accounts.** RevenueCat gets no custom user ID and no attributes.
  [privacy policy, Entitlements.swift]
- **Delete, move or squish anything on its own.** There is no background or automatic cleanup.
- **Claim performance.** Never "boost", "free RAM", "speed up" or "optimize your phone". Monitor is read-only.
  [ADR-0002]
- **Fall back to fake AI.** If the model can't load, search says it's unavailable. The stub embedder never ships.
  [AGENTS.md Rules]
- **Hide candidates to push a decision.** "Looks done" is a hint only. Weak matches are labeled "weaker match".
  [spec §5]
- **Gate the free tier behind the paywall.** It can be closed, and the free tier keeps working. [PaywallView]
- **Let someone work past the free limit without saying so first.** Never a surprise at the last step.
  [docs/data-rules/free-limit.md]

## Tone inside the app

Plain, calm and specific. No jokes at the expense of someone's photos, and no shaming: Roll never calls a library
messy, even when its owner does. No countdowns, fake urgency or fake discounts on the paywall. The purchase terms
always sit under the button, readable: one payment, nothing renews, Restore works. Never quote other companies'
prices (iCloud+ or anyone else's): they vary by country and change.
