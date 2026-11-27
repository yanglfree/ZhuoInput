#!/usr/bin/env python3
"""Keep only the newest N downloadable releases; drop the rest from storage + history.

Usage:
    scripts/prune_releases.py            # dry-run, lists what would be deleted
    scripts/prune_releases.py --yes      # delete local + R2 artifacts of old versions
    scripts/prune_releases.py --keep 3 --yes

The changelog page keeps the human-facing history; this only removes the installers of
versions that fell out of the download window (they stay documented in website/changelog.html).
"""

from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import sys
from pathlib import Path

ROOT_DIR = Path(__file__).resolve().parent.parent
WEBSITE_DIR = ROOT_DIR / "website"
DOWNLOADS_DIR = WEBSITE_DIR / "downloads"
HISTORY_PATH = WEBSITE_DIR / "releases-history.json"
BUCKET = "zhuoinput-releases"


def load_json(path: Path, default):
    if not path.is_file():
        return default
    return json.loads(path.read_text(encoding="utf-8"))


def write_json(path: Path, data) -> None:
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def version_key(version: str) -> tuple[int, ...]:
    return tuple(int(part) for part in version.split("."))


def release_files(entry: dict) -> list[str]:
    out: list[str] = []
    for files in entry.get("platforms", {}).values():
        for item in files:
            name = item.get("filename")
            if name and name not in out:
                out.append(name)
    return out


def delete_r2_object(filename: str) -> bool:
    if not shutil.which("wrangler"):
        print(f"[prune] WARNING: wrangler not found, kept r2://{BUCKET}/downloads/{filename}", file=sys.stderr)
        return False
    result = subprocess.run(
        [
            "wrangler",
            "r2",
            "object",
            "delete",
            f"{BUCKET}/downloads/{filename}",
            "--remote",
        ],
        cwd=ROOT_DIR,
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        print(
            f"[prune] WARNING: failed to delete r2://{BUCKET}/downloads/{filename}: "
            f"{(result.stderr or result.stdout).strip()}",
            file=sys.stderr,
        )
        return False
    return True


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--keep", type=int, default=None, help="number of downloadable versions (default: history.retention or 5)")
    parser.add_argument("--yes", action="store_true", help="actually delete (default: dry-run)")
    parser.add_argument("--skip-r2", action="store_true", help="only delete local copies")
    args = parser.parse_args()

    history = load_json(HISTORY_PATH, {"retention": 5, "releases": []})
    keep = args.keep or int(history.get("retention", 5))
    releases = sorted(
        history.get("releases", []),
        key=lambda e: (version_key(e["version"]), e.get("builtAt", "")),
        reverse=True,
    )
    keepers, doomed = releases[:keep], releases[keep:]

    print(f"[prune] retention={keep}; keeping: {', '.join(e['version'] for e in keepers) or '(none)'}")
    if not doomed:
        print("[prune] nothing to prune")
        return 0

    for entry in doomed:
        print(f"[prune] v{entry['version']} is outside the download window")
        for filename in release_files(entry):
            local = DOWNLOADS_DIR / filename
            print(f"[prune]   - {filename}")
            if not args.yes:
                continue
            if local.is_file():
                local.unlink()
                print(f"[prune]     deleted local {local.relative_to(ROOT_DIR)}")
            if not args.skip_r2:
                if delete_r2_object(filename):
                    print(f"[prune]     deleted r2://{BUCKET}/downloads/{filename}")

    if args.yes:
        history["releases"] = keepers
        write_json(HISTORY_PATH, history)
        print(f"[prune] history trimmed to {len(keepers)} version(s)")
    else:
        print("[prune] dry-run: re-run with --yes to delete")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
