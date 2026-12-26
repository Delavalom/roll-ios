# Roll: agent guide

On-device AI photo cleanup for iPhone (iOS 18+, Swift 6, SwiftUI). Requires Xcode 26+ / Swift 6.2. Spec: `docs/superpowers/specs/2026-10-22-roll-design.md`. Plan: `docs/superpowers/plans/2026-10-22-roll.md`. Milestones: `docs/MILESTONES.md`.

Product guardrails (what Roll does and doesn't do; check copy and growth ideas against it): `PRODUCT_GUARDRAILS.md`. Praktika learnings and what they changed here (outcome-first paywall copy, one-time "pay once" anchor): `docs/learnings/2026-11-praktika.md`.

## Start here

1. `cp Team.xcconfig.example Team.xcconfig` and fill it in (team id, and `RC_PUBLIC_KEY`: the RevenueCat public SDK key; empty means free tier only). It is gitignored.
2. Tools come from mise (`mise.toml` pins `just` and `xcodegen`): run `mise trust && mise install`. Then call recipes as `~/.local/share/mise/shims/just <recipe>` or `mise exec -- just <recipe>`, so it works without shell activation.
3. `just gen` regenerates `Roll.xcodeproj` from `project.yml` (never committed, never hand-edited). `just build` builds for the iOS Simulator. `just test` runs the RollCore unit tests on macOS.
4. `just status` writes STATUS.md (gitignored, never edited by hand): the milestone checklist plus the last `just test` run's results (JUnit XML in `Packages/RollCore/.build`).
5. `just seed-sim` creates (or erases) the Roll-QA simulator on the newest iOS runtime and seeds it from `artifacts/seed/` (`scripts/make_seed_media.py`; needs ffmpeg and Pillow). `just uitest` runs the UI smoke test on it; re-seed after two runs (each deletes 5 screenshots).
6. CI (`.github/workflows/ci.yml`) runs only on `workflow_dispatch` while the repos are private (macOS minutes are billed); switch it to push/pull_request when they go public. Without a `GH_PAT` secret it can't check out the sibling, so `Package.swift` shrinks to Library, Signals and Monitor (also `ROLL_WITHOUT_GEMMA=1`) and the app build is skipped.

The embedding package is a sibling checkout at `../embeddinggemma-coreml/swift` (path dependency); both repos must sit side by side. To test RollCore against another checkout of it (e.g. a worktree of an unmerged branch), set `ROLL_GEMMA_PATH` to its `swift` folder (absolute, or relative to `Packages/RollCore`): `ROLL_GEMMA_PATH=/path/to/egcm-worktree/swift swift test`. Only SwiftPM reads it; the Xcode project (project.yml) always uses the sibling.

## Map

Where everything lives and what each module does: `docs/agents/map.md`. Read it before looking for code.

## Rules

- Core logic goes in RollCore with tests, never in views. TDD: failing test first (Swift Testing).
- Every destructive PhotoKit call lives only in `Commit/PhotoKitCommitter.swift` or `Squish/ReplaceFlow.swift`.
- No network except the model download (`ModelInstall`'s `BackgroundTransport`, Hugging Face) and RevenueCat. No analytics SDKs.
- Copy rule (ADR-0002): never "boost", "free RAM", "speed up" or any performance claim. Sizes are always "about".
- **`StubEmbedder` is for tests and previews only.** If the real model fails to load, the result is "search unavailable" (signals-only indexing continues). Never fall back to the stub in a shipping path, because stub vectors in the real index are garbage. Switching embedder revisions wipes the index (`VectorStore` resets it, clears `asset.embedded` and drops every swipefile classifier in the same transaction).
- `VectorIndex` is not Sendable: it lives privately inside the `VectorStore` actor.
- **Commit order for embeddings:** `vectors.upsert` (batch) → `vectors.save()` → `repo.markEmbedded(ids:)`. Never flag an asset embedded before the vector file holding it is saved. `VectorStore.reconcile()` (also run on open) clears any flag without a vector.
- Each writer touches only its own columns: Vision signals via `Repositories.commitSignals` (never touches `embedded`), the embedded flag via `markEmbedded` / `clearEmbedded`, library metadata via `upsertAssets`. Re-embedding after a model change therefore never erases signals. `replaceAssetsForTesting` is for test fixtures.
- Quota is spent after the change succeeds (ADR-0003): `PhotoKitCommitter` records each successful change with `Repositories.recordApplied`, then calls `FreeQuota.consumeUpTo`. A declined system prompt costs nothing.
- Data rules, one file each: `docs/data-rules/`.
- RevenueCat stays in the app target (`App/Entitlements.swift`). RollCore asks `ProStatus`. The SDK key comes from `RC_PUBLIC_KEY` in Team.xcconfig via the Info.plist key `RCPublicKey`; never commit or print it. Simulators, previews and `-UITest`/`-QA` launches get no key (`docs/data-rules/customer-counts.md`). DEBUG builds launched with `-RCTestStore` use the RevenueCat Test Store key instead (`RC_TEST_STORE_KEY` → `RCTestStoreKey`; project.yml forces it empty for Release). The Test Store has no free trials.
- **Indexer wiring (Task 13).** `RollApp.init` calls `IndexScheduler.register(indexer:)` (BackgroundTasks needs it before launch finishes). Build the `Indexer` with `embedder: nil` until `GemmaEmbedder.load` succeeds, then call `setEmbedder(_:openVectors:)`; the closure opens `VectorStore` for the given revision and dimensions. The Indexer stops the active run, drains its writes, opens the store and starts the embed-only catch-up, in that order. Callers of the stopped run are carried over; a limited caller (the taste scan's `run(limit: 500)`) gets its limited run back first and the catch-up follows it. Don't open the store yourself first: a new revision wipes the file. On `scenePhase == .background` call `IndexScheduler.appDidEnterBackground(indexer:)` (flush, stop, schedule). Feed `ChangeObserver` changes to `indexer.apply(_:)`, then `run()`. `sync()`/`apply()` run one at a time; concurrent `run()` calls share a run (the taste scan uses `run(limit: 500)`). Ranking and search must filter `deleted = 0`. Vectors of deleted or edited assets are purged through the attached store; pass `vectors:` without `embedder:` to purge through a store already open at the last revision while the model loads. With no store at all, `VectorStore.reconcile()` on the next open removes every vector that no live, flagged row claims. `Repositories.resetFailures()` retries assets whose loads failed 3 times.
