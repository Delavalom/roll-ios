# On-this-iPhone totals

A number that says "on this iPhone" is shown only after Roll checked where the originals it counts are, says "so far" while some of them aren't checked, and leaves out what the user kept in that category's own pile. Full stop.

Why: a fresh install showed 0 GB to free and no number on the paywall because nothing had been checked when the taste scan added up (2026-12-26, a real library with 39.1 GB to free if its originals were local); Home's library line stopped at 83.3 of 170.5 GB, and its Screenshots card still counted 1,567 kept ones.

Guard tests: `FirstLookTests` (`aFreshInstallWithLocalOriginalsGetsAPitch`, `everythingInICloudClaimsNothing`), `LibraryLocalityTests` (`runUntilIdleGivesTheLibraryLineItsFullSize`), `KeptPhotosTests` (`aKeptScreenshotIsNotInHomesScreenshotTotal`), and the UI test `OnboardingPitchTests`.
