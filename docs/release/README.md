# What shipped

One row per App Store version. This table is the home for version, build, dates and outcome; the linked record has the
details. `just release-records` compares it, and `project.yml`, with App Store Connect (read-only).

| Version | Build | Submitted (UTC) | Live | Store state | What was new | What it tested | How it did | Record |
|---|---|---|---|---|---|---|---|---|
| 1.0 | 3 | 2026-11-10 | 2026-11-11 | live, replaced | First release: cleanup piles, duplicates, squish, one-time Roll Pro | not recorded | not recorded | [testflight-1.md](testflight-1.md) (build 2, before review) |
| 1.1 | 5 | 2026-11-17 | not recorded | live, replaced | Find: search, albums, living albums | not recorded | not recorded | [1.1-find.md](1.1-find.md) (build 4: submitted 2026-11-16, then withdrawn) |
| 1.2 | 7 | 2026-11-27 | not recorded | live, replaced | Setup that finishes, faster grids | First three screenshots lead with cleanup | not recorded | [1.2-6.md](1.2-6.md), [1.2-7.md](1.2-7.md) |
| 1.3 | 8 | 2026-12-14 | 2026-12-16 | live | Done-screen wave, swipe deck follows the drag | nothing (design polish) | not recorded | [1.3-8.md](1.3-8.md) |

- **What it tested:** the one change you expect to move a number, and the number. "nothing" is a fine answer.
- **How it did:** App Store Connect's own figures (downloads, conversion, purchases) for the two weeks after it went
  live against the two weeks before. Roll has no analytics, so the only other source is RevenueCat (customers and
  purchases per version), and its customers include simulator runs, TestFlight and Apple's reviewers, not just people
  using Roll. Write "not recorded" rather than a guess.
- A release isn't finished until its record is on `main` and it has a row here with its outcome.

## Signing: one profile per target

The widget is its own App ID, so an archive needs two App Store profiles. This replaces step 1 of the recipe in
[1.2-6.md](1.2-6.md), which named one profile for the whole project.

| Target | Bundle ID | Profile | Expires |
|---|---|---|---|
| Roll | `com.delavalom.roll` | Roll App Store 2026-11-16 | 2027-10-29 |
| RollWidget | `com.delavalom.roll.widget` | Roll Widget App Store 2026-12-26 | 2027-10-29 |

Both carry the App Group `group.com.delavalom.roll`; without it the widget shows nothing.

1. Append to `Team.xcconfig`, and remove it again afterwards:

   ```
   PROVISIONING_PROFILE_SPECIFIER = $(ROLL_PROFILE_$(TARGET_NAME))
   ROLL_PROFILE_Roll = Roll App Store 2026-11-16
   ROLL_PROFILE_RollWidget = Roll Widget App Store 2026-12-26
   ```
2. Archive as in `1.2-6.md`, step 2.
3. Name both profiles in the export options' `provisioningProfiles`, one per bundle ID.
