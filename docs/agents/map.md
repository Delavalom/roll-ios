# Map of the repo

Part of `AGENTS.md`. Update it when a folder, module or its job changes.

Present:

```
App/                      RollApp (registers IndexScheduler, builds AppModel), RootView (onboarding or the 3 tabs),
                          PrivacyOverlay (PrivacyShield: an opaque UIWindow at .alert + 1), Info.plist, PrivacyInfo.xcprivacy, entitlements, assets
  AppModel.swift          @Observable @MainActor composition root: database, Indexer (no embedder until the model
                          loads), loadModel → setEmbedder → SwipefileEngine, indexing lifecycle, change observer,
                          scenePhase hand-off, deck(for:) (engine or SignalDeck), committer + ReplaceFlowRunner,
                          launch squish reconcile; AppEnvironment swaps in previews
  EmbedderLoader.swift    GemmaLoader (ModelInstaller + GemmaActivator; in DEBUG, EGCM_MODEL_PATH or a bundled copy override it),
                          ModelIssue / StubLoader (DEBUG only: previews, -UITestStubEmbedder); RollApp's delegate hands
                          background-session events to BackgroundTransport
  Features/Onboarding/    one intro page, permission, TasteScanView (run(limit: 500), alone: the model loads after its results), the paywall (with the scan's PaywallPitch),
                          then the setup step (Features/Setup: SetupView, Home's SetupCard)
  Setup/ + AppModel+Setup SetupModel (progress, foreground lease, notification), AppSetupWork (loadModel + indexing loop
                          as RollCore Setup's SetupWork), ContinuedSetup (iOS 26 BGContinuedProcessingTask), SetupText
  Features/Home/          HomeModel (CleanupScanner, throttled rescans on libraryRevision), cards, squish recovery banner,
                          living-album offers ("12 new photos for Soccer")
  Features/Ask/           AskModel (+Find: engine.find with FindConfig.shipping, closest 12 when refused, seeds, album
                          drafts), AnswerView + FindResultBody (FindAnswer: event sections, weaker fold, notes), chips
  Features/Find/          Make album (AlbumMakerModel/View: AlbumSelection grid, tap or swipe to select (DragSelectGesture,
                          Photos-style, autoscrolls at the edges) → AlbumQueue → CommitModel), album
                          created (Keep this album updated, Make a video), LivingAlbumsModel (EventPass + newMatches
                          after indexing drains; offers only, never adds silently)
  Features/Memories/      MemoryVideoExporter, PhotoKitReelSource, MemoryVideoModel/View (progress, cancel, preview,
                          Share, Save to Photos add-only), behind Features.memoryVideos (Shared/Features.swift)
  Features/Swipefiles/    list, NewSwipefileView, SwipeReviewView/Model (card stack; CardImages prefetches the top 4,
                          a card with nothing on screen can only be skipped; SwipeHint explains the swipes once on an Ask
                          answer's stack, flag in defaults), CommitSheet/CommitModel
  Features/Duplicates/    Duplicates and Similar shots (SetsModel over SetPicks); see docs/design/picks.md
  Features/Picks/         pick-to-delete grids and the Clean up checklist; every flow ends in CommitSheet
  Features/Squish/        SquishView/Model: SquishCatalog, toggles, "Not squishable yet"; queues under __squish__
  Features/OnThisDay/     OnThisDayModel (today's photos from earlier years, streak in defaults, the widget's snapshot, written
                          only while a widget is installed), Home's card, the deck screen (SwipeReviewView + OnThisDayDeck)
  Features/Monitor/       MonitorModel over DeviceSampler (onAppear/onDisappear), gauges, Swift Charts history
  Shared/                 Thumbnail (ThumbnailProvider), ByteFormat, ModelStatusView, PreviewData (DEBUG),
                          UIKitBackgroundExecution, WiFi
  Entitlements.swift      @Observable @MainActor RevenueCat wrapper (the only RevenueCat import): isPro, offerings,
                          purchase, restore; conforms to ProStatus and PurchaseProvider
  Features/Paywall/       PaywallView + PaywallModel over PurchaseProvider (MockPurchaseProvider for previews)
  Features/Months/        MonthsModel (every month with its count and what's left, the one to offer), Home's card, the list by
                          year, one month's screen (SwipeReviewView + MonthDeck + SwipeRun: "N to go", done, next month)
Widget/                   RollWidget extension ("On this day", small and medium): links only OnThisDay and reads the snapshot in
                          the App Group container; no database, Photos access or network. Taps open roll://on-this-day
Packages/RollCore/        Local SwiftPM package; one target per module
  OnThisDay/              pure, no dependencies: DayKey, which days match (February 29 included), Streak, WidgetSnapshot/Store
  Embedding/              Embedder protocol, StubEmbedder, GemmaEmbedder (.cpuAndNeuralEngine), GemmaActivator (extracted
                          folder → EmbeddingGemma.load(.installed(folder, repo:, revision:)) with the folder's own repo and
                          revision: moved into the package's store, not copied, compiled once; downloads again only when
                          the package says .downloadFailed, i.e. neither its install nor the files are there)
  Dither/                 the done screen's ember wave as pure math (8×8 Bayer, four sines, the sweep mask, the one
                          1.6 s run); App/DesignSystem/DitherWave draws it
  Setup/                  SetupCoordinator (actor): model then library read, leases per runner (foreground, iOS 26
                          continued task, overnight job), derived not stored, one creeping progress bar (SetupProgress)
  ModelInstall/           ModelLocation (model folders in the App Group container, moved once), PublishedModel.current (THE constant to set at publish: repo, commit, manifest sha256),
                          ModelManifest (manifest.json: one .aar + size + sha256), DownloadPolicy (Wi-Fi, not expensive,
                          not Low Data Mode, unless the person allows mobile data), InstallSpace (archive + 2x unpacked: covers
                          archive + unpacked while extracting and unpacked + compiled while the package compiles),
                          AppleArchiveExtractor, ModelInstaller (actor: <rev>.partial → <rev>/ = .roll-model.json + model/;
                          the activator gets model/ and the marker's ModelIdentity, and only the marker stays; old
                          revision in use until the new one is staged, then deleted), BackgroundTransport (background URLSessions, resumable; its bookkeeping
                          is TransportBook, tested without a network)
  Store/                  GRDB schema (latest version: Schema.swift; v10: assetText + FTS5 keyword index, Repositories.keywordCoverage; v11: location,
                          events, saved searches; v12: assetTag + assetTagRead scene labels, Repositories+Tags; RankingChanges
                          counts tag writes apart as tagGeneration), records, Repositories, VectorStore (actor over EmbeddingIndex),
                          squishJournal, squishRefusal (remembered run-time refusals; hold while asset.modified is unchanged)
  Entitlements/           FreeQuota (policy only; the counter is Repositories.consumeCounter; FreeAllowance: what the card stack says about it; `countsAlbumAdds` is THE
                          switch for whether album adds spend free items, false today), ProStatus protocol
  Commit/                 CommitPlanner (pure; `protecting:` keeps one shot of a duplicate group), PhotoKitCommitter
                          (deletes in chunks of 500, albums, squishes via the SquishRunner seam; records with
                          recordApplied, then spends quota; retrySquishDeletes enforces the free quota itself),
                          SquishRunner protocol
  Dedupe/                 DuplicateGrouper (no chaining: bursts, then exact-hash copies, then moments: each member within 60 s and print distance < 0.30 of the group's first shot, up to 64 checked; injected print distance), KeeperPolicy
  Squish/                 SquishCandidates + SquishPlanner (spec §8 rules, 30% savings floor; depends on Store only), SquishEligibility (typed refusals incl. formats), VideoSquisher (HEVC export), PhotoSquisher (HEIC 0.8, keeps gain map + metadata), ReplaceFlow (needs full access; prepare copies, journaled in Store, then one commitDeletes that re-verifies inside the change block; PhotoKit behind an internal seam, iOS only)
  Ranking/                Preset (filters, boosts, prompts), Scorer, LogisticClassifier (vDSP), SwipefileEngine (actor: in-memory candidate rows (CandidatePool, refreshed after ranking-relevant writes) + one VectorStore.dotAll matrix product, aligned as integers (PoolScores); untrained piles on each query's own scale (QueryScale, z >= 2) with weaker matches folded (Fold, 0.4); rank-based once trained, class-balanced retraining, isLikelyExhausted); SwipeDeck protocol + SignalDeck (Screenshots/Blurry/Big videos without the model); LibrarySearch (typed queries: z + keyword coverage, DigUp-style), SearchTerms; Find/ (FindSearch V0-V5,
                          FindConfig: `FindConfig.shipping` is THE config the app ships (Ask, more like these, living
                          albums), tuned from the find eval (ADR-0006: V0 + cut 0.6 + nothing-found, understanding with
                          holiday words kept and soft places, tags, events for sections only); TagIndex (labels folded
                          once, loaded by CandidatePool per tag write); FindAnswer, AlbumSelection, SeedPick, LivingAlbumInbox)
  Overview/               CleanupSummary/CleanupScanner (Home categories, duplicate groups minus keepers, freeable total:
                          deletions at full size + big videos at SquishPlanner.offer savings; journaled copies and
                          open squishes excluded; groups() reads feature prints, scan(groups:) the slim rows),
                          Months + MonthDeck (MonthKey, dates only, no model; queues __months__; a kept photo stays decided),
                          OnThisDay + OnThisDayDeck (dates only, no model; queues __onthisday__; keeps return after 180 days),
                          DuplicateReview (kept shots under __duplicates__ / __similar__), SetPicks, SystemSwipefile (hidden "__" swipefiles),
                          RatingAsk (when the done screen may ask for a rating; App/Shared/RatingAsker keeps the last ask),
                          PaywallPitch (the paywall's "Free about X on this iPhone" from the on-device headline, 100 MB floor)
  SquishBridge/           ReplaceFlowRunner (ReplaceFlow as Commit's SquishRunner; PreparedRegistry; reconcile),
                          SquishRefusal (UI text), SquishCatalog (skips remembered refusals), SquishQueue (__squish__)
                          CandidateChecks (after indexing drains: LocalityScanner, then SquishFormatScreen; timeouts,
                          one round at a time, each item checked at most once an hour)
  Monitor/                HostStats (Mach memory + CPU ticks, pure load()), StorageStats, DeviceSampler (@Observable, 1 Hz, 60-sample ring); read-only, no performance claims
  Library/                SizeEstimator, AssetSnapshot, thumbnails/frames (ThumbnailResult), change observer; PhotoKit parts are iOS-only;
                          CardImage (ImageRequestSpec, CardImageLoader: best local image, else a download on Wi-Fi only,
                          else "unavailable", 8 s lookup timeout; CardGate; CardPrefetch), SwipeVerdict (gate → record, skip
                          or ignore: only a card on screen records), SharedWiFiCheck + NetworkPath (Low Data Mode allowed)
  Signals/                Vision signals: blur, aesthetics, feature print (FP01 raw floats), dHash, sensitive content; AssetSignals; TextRecognizer (.accurate at 960 px, no language correction); SceneClassifier (VNClassifyImageRequest, Find tags)
  Indexer/                TextIndexer (words of gated images: screenshots + isUtility, after indexing drains, pauses from thermal .fair);
                          TagIndexer (Vision scene labels of every analysed photo at 360 px, >= 0.1 top 10, after the text pass,
                          same throttling, unread when no local image); Indexer actor (sync/apply, run(limit:allowNetwork:), flush, cancel, setEmbedder(_:openVectors:), AsyncStream progress) over LibrarySource/SignalSource/
                          IndexRepository/VectorSink protocols; ThermalGate; IndexScheduler (BGProcessingTask, iOS)
UITests/                  SmokeTests: launch, and the seeded flow (onboarding → taste scan → Screenshots → swipe 5 →
                          apply → system delete alert → count drops by 5); PaywallTests: the one-time price, terms and
                          links (local price, no key; the Test Store offering only with `TEST_RUNNER_ROLL_TEST_STORE=1`); OnboardingPitchTests: the paywall repeats the taste scan's number; FindFlowTests: search → Make album (deletes nothing), plus a tour with -UITestNoRefusal (the stub embedder never clears the nothing-found test). DEBUG launch args -UITestStubEmbedder,
                          -UITestSkipPaywall, -UITestLocalPlan, -UITestFreeLeft <n>, -UITestUnlockPro, -UITestResetState (keeps the squish
                          journal while a squish is open), -UITestOpen paywall|squish, -UITestTab. DeviceQATests: device QA (docs/qa/); -QAAlbum runs
                          use their own database under Application Support/qa
Roll.storekit             Local StoreKit config (roll_pro_lifetime, $14.99 once). The Run action of the Roll scheme only (project.yml), so it applies
                          when Xcode runs the app (Cmd-R); simctl launches, `xcodebuild test`, Release and archives
                          use the App Store. Only reaches Cmd-R on an iPhone, without -UITest/-QA arguments. Keep it in step with App Store Connect.
scripts/                  seed_sim.sh + make_seed_media.py (Roll-QA), gen_status.py (STATUS.md), device_udid.py,
                          make_test_fixtures.py, qa_restock.sh + make_qa_restock_media.py (device QA album restock,
                          -QARestock), check_release_no_qa.sh (`just release-check`: no DEBUG QA code in
                          Release; run before TestFlight), eval/ (pile-eval: evals/piles.json, proxy-labelled queries,
                          against a private copy of a library's Store + index; docs/investigations/2026-10-29-pile-eval.md)
.github/workflows/ci.yml  manual-only CI (see Start here)
docs/                     release/README.md (what shipped), MILESTONES.md, decisions/ (ADRs), superpowers/ (spec, plan), legal/ (privacy policy and terms:
                          the source of truth for the site)
site/                     https://roll.delavalom.com (Cloudflare Worker roll-site, `cd site && mise exec -- wrangler deploy`;
                          was Vercel until 2026-11-16): `python3 site/build.py` renders
                          docs/legal/*.md + src/pages into public/ (committed, served as is; values in site.json)
```
