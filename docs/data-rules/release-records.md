# Release records

A release is done when its record is on `main` with a row in `docs/release/README.md` and `just release-records`
reports 0 mismatches. Full stop.

- **Why:** on 2026-12-26 `main` said 1.2 (6) while the App Store had 1.3 (8).
- **Guard:** `scripts/check_release_records.py` (tests in `scripts/test_check_release_records.py`).
