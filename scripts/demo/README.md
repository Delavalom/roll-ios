# Demo recordings

A scripted run of the real app on a simulator, recorded end to end, for a launch or showcase video. A UI test drives
Roll (typing, swipes, opening piles) and writes a marker per step, so the edit can cut the raw recording at exact
moments.

| File | What |
|---|---|
| `record-demo.sh` | Copies a demo test into `UITests/`, builds, sets the status bar to 9:41, records the simulator while the test runs, then removes the test again |
| `ShowcaseDemoTests.swift`, `record.sh` | The showcase: ask a few queries, swipe through a pile, undo |
| `FindDemoTests.swift`, `record-find.sh` | Roll 1.1: find a trip, make an album, then clear a pile. Also writes the App Store screenshot sources |

The tests live here and not in `UITests/`, so `just uitest` and CI never run them.

## Rules

- Real app, real model, real footage. Never mock or draw app screens.
- The demo deletes nothing: swipes are undone or stay queued. `testFindShowcase` adds one album to the simulator.
- Only a seeded library of public-domain or CC0 images. Never personal photos.
- Label the footage as recorded on the iOS Simulator. Its speed isn't a phone measurement (ADR-0002).

## Run

1. Make a simulator named `Roll-Demo` and add the images: the 200 fixtures in `../embeddinggemma-coreml/fixtures/images`,
   plus the Lisbon trip from `scripts/make_demo_trip.py` for the Find demo. The first launch of a new build compiles the
   model (about 20 minutes), so never do it right before a talk.
2. Pick queries. This logs what each one returns (`SCOUT` lines in `test.log`) and saves screenshots in `shots/`:
   `TEST=RollUITests/ShowcaseDemoTests/testScoutQueries scripts/demo/record.sh "receipts|food|memes"`
3. Record: `scripts/demo/record.sh "receipts|screenshots of chats"` or `scripts/demo/record-find.sh "Lisbon 2024"`.
   `SKIP_BUILD=1` reuses the last build.
4. Cut `showcase.mp4` at `marker - start` seconds.

Paths starting with `../` are beside the repo folder; set `LABS` when you run from a worktree somewhere else. Output
goes to `../showcase/work/` unless you pass a folder. The model comes from
`../embeddinggemma-coreml/artifacts/s7_publish/upload`; `ROLL_MODEL_PATH` overrides it.
