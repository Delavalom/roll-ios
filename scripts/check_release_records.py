#!/usr/bin/env python3
"""Checks that main's release records match App Store Connect (`just release-records`). Read-only.

Fails when a build was uploaded with a higher number than project.yml's, when an App Store version is newer than
project.yml's, or has no row in docs/release/README.md, or its row names another build, says it isn't live when it is,
or links to no record of its own; when the table lists a version the store doesn't have; and when AGENTS.md names a Roll Pro product that Roll.storekit doesn't sell.

Exit 0: they match. Exit 1: a finding. Exit 2: the check couldn't run (no `asc`, not signed in): never read as a pass.
Standard library only. Tests: `python3 -m unittest scripts/test_check_release_records.py`.
"""
import json
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP = "6826174715"
FIRST_NAMED_RECORD = (1, 2)  # from 1.2 on a record is named <version>-<build>.md
LIVE = {"READY_FOR_DISTRIBUTION", "READY_FOR_SALE", "REPLACED_WITH_NEW_VERSION"}


def number(version):
    return tuple(int(part) for part in re.findall(r"\d+", version))


def project_version(text):
    marketing = re.search(r'^\s*MARKETING_VERSION: "([\d.]+)"', text, re.M)
    build = re.search(r'^\s*CURRENT_PROJECT_VERSION: "(\d+)"', text, re.M)
    if not marketing or not build:
        raise ValueError("project.yml has no MARKETING_VERSION or CURRENT_PROJECT_VERSION")
    return marketing.group(1), int(build.group(1))


def table(text):
    """The rows of docs/release/README.md: {version: {build, live, records}}."""
    rows = {}
    for line in text.splitlines():
        cells = [cell.strip() for cell in line.strip().strip("|").split("|")]
        if line.startswith("|") and len(cells) == 9 and re.fullmatch(r"\d+(\.\d+)+", cells[0]):
            rows[cells[0]] = {"build": cells[1], "live": cells[4].startswith("live"),
                              "records": re.findall(r"\]\(([^)]+)\)", cells[8])}
    return rows


def findings(marketing, build, rows, store, newest_build, record_exists):
    """`store`: [{version, state, build}] from App Store Connect, `newest_build` its highest uploaded build number."""
    found = []
    if newest_build > build:
        found.append(f"build {newest_build} was uploaded, but project.yml on this checkout says {build}")
    for item in store:
        version, row = item["version"], rows.get(item["version"])
        if number(version) > number(marketing):
            found.append(f"version {version} is in App Store Connect, but project.yml says {marketing}")
        if row is None:
            found.append(f"version {version} has no row in docs/release/README.md")
            continue
        if row["build"] != item["build"]:
            found.append(f"version {version} has build {item['build']}, the table says {row['build']}")
        if (item["state"] in LIVE) != row["live"]:
            found.append(f"version {version} is {item['state']}, the table disagrees")
        records = row["records"]
        if number(version) >= FIRST_NAMED_RECORD:
            records = [name for name in records if name == f"{version}-{row['build']}.md"]
        if not any(record_exists(name) for name in records):
            found.append(f"version {version} links to no release record of its own that exists")
    for version in sorted(rows.keys() - {item["version"] for item in store}, key=number):
        found.append(f"docs/release/README.md lists version {version}, which App Store Connect doesn't have")
    return found


def product_findings(agents, storekit):
    sold = {product["productID"] for product in storekit.get("products", [])}
    for group in storekit.get("subscriptionGroups", []):
        sold |= {plan["productID"] for plan in group.get("subscriptions", [])}
    named = set(re.findall(r"\broll_pro_\w+", agents))
    return [f"AGENTS.md names {name}, which Roll.storekit doesn't sell" for name in sorted(named - sold)]


def asc(*arguments):
    result = subprocess.run(["asc", *arguments, "--output", "json"], capture_output=True, text=True, timeout=120)
    if result.returncode != 0:
        raise RuntimeError(f"asc {' '.join(arguments[:2])} failed (exit {result.returncode})")
    return json.loads(result.stdout)


def store_facts():
    versions = asc("versions", "list", "--app", APP, "--paginate")["data"]
    store = []
    for version in versions:
        name = version["attributes"]["versionString"]
        detail = asc("versions", "view", "--version-id", version["id"], "--include-build")
        state = version["attributes"].get("appVersionState") or version["attributes"].get("appStoreState")
        build = detail.get("buildVersion")
        if not state or (state in LIVE and not build):
            raise RuntimeError(f"App Store Connect gave no state or build for version {name}")
        store.append({"version": name, "state": state, "build": build or "none"})
    builds = asc("builds", "list", "--app", APP, "--processing-state", "all", "--paginate")["data"]
    if not store or not builds:
        raise RuntimeError("App Store Connect returned no versions or no builds")
    return store, max(int(item["attributes"]["version"]) for item in builds)


def main():
    try:
        marketing, build = project_version((ROOT / "project.yml").read_text())
        rows = table((ROOT / "docs/release/README.md").read_text())
        products = product_findings((ROOT / "AGENTS.md").read_text(), json.loads((ROOT / "Roll.storekit").read_text()))
        store, newest = store_facts()
    except (OSError, ValueError, KeyError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"ERROR: the check couldn't run: {error}", file=sys.stderr)
        return 2
    found = products + findings(marketing, build, rows, store, newest,
                                lambda name: (ROOT / "docs/release" / name).is_file())
    for line in found:
        print(f"FAIL: {line}")
    print(f"{len(found)} mismatches between main's release records and App Store Connect")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
