"""python3 -m unittest scripts/test_check_release_records.py"""
import pathlib
import sys
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import check_release_records as check  # noqa: E402

HEADER = "| Version | Build | Submitted | Live | Store state | New | Tested | Did | Record |\n|---|---|---|---|---|---|---|---|---|\n"
ROW = "| 1.3 | 8 | 2026-12-14 | 2026-12-16 | live | x | y | z | [a](1.3-8.md) |\n"
LIVE = {"version": "1.3", "state": "READY_FOR_DISTRIBUTION", "build": "8"}


def run(marketing="1.3", build=8, text=HEADER + ROW, store=(LIVE,), newest=8, exists=lambda name: True):
    return check.findings(marketing, build, check.table(text), list(store), newest, exists)


class Records(unittest.TestCase):
    def test_matching_records_pass(self):
        self.assertEqual(run(), [])

    def test_a_build_newer_than_the_project_fails(self):
        self.assertEqual(len(run(build=6)), 1)

    def test_a_newer_store_version_fails(self):
        self.assertEqual(len(run(marketing="1.2")), 1)

    def test_versions_compare_as_numbers(self):
        ten = {**LIVE, "version": "1.10"}
        self.assertEqual(len(run(marketing="1.9", text=HEADER + ROW.replace("1.3", "1.10"), store=[ten])), 1)
        self.assertEqual(run(marketing="1.10", text=HEADER + ROW.replace("1.3", "1.10"), store=[ten]), [])

    def test_a_missing_row_fails(self):
        self.assertEqual(len(run(text=HEADER)), 1)

    def test_the_wrong_build_fails(self):
        self.assertEqual(len(run(store=[{**LIVE, "build": "7"}])), 1)

    def test_a_live_version_still_waiting_in_the_table_fails(self):
        self.assertEqual(len(run(text=HEADER + ROW.replace("| live |", "| in review |"))), 1)

    def test_a_missing_record_file_fails(self):
        self.assertEqual(len(run(exists=lambda name: False)), 1)

    def test_another_versions_record_fails(self):
        self.assertEqual(len(run(text=HEADER + ROW.replace("1.3-8.md", "1.2-7.md"))), 1)

    def test_a_version_the_store_does_not_have_fails(self):
        self.assertEqual(len(run(text=HEADER + ROW + ROW.replace("1.3", "1.4"))), 1)

    def test_a_product_that_is_not_sold_fails(self):
        storekit = {"products": [{"productID": "roll_pro_lifetime"}], "subscriptionGroups": []}
        self.assertEqual(check.product_findings("sells roll_pro_lifetime", storekit), [])
        self.assertEqual(len(check.product_findings("sells roll_pro_weekly", storekit)), 1)

    def test_project_versions_are_read(self):
        self.assertEqual(check.project_version('  MARKETING_VERSION: "1.3"\n  CURRENT_PROJECT_VERSION: "8"\n'), ("1.3", 8))


if __name__ == "__main__":
    unittest.main()
