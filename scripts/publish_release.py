#!/usr/bin/env python3
"""Publish one platform's artifacts for a version and refresh the website release data.

Usage:
    scripts/publish_release.py --version 0.2.1 --platform windows
    scripts/publish_release.py --version 0.2.2 --platform macos --source build/releases

What it does:
  1. copies/renames the built artifacts into ``website/downloads/``;
  2. refreshes ``website/releases.json`` (that platform's block + top-level version);
  3. records the release in ``website/releases-history.json`` (newest first);
  4. regenerates ``website/downloads/SHA256SUMS.txt`` for every currently published file;
  5. runs ``sync_website_releases.py`` and ``check_website.py``.

Old versions are *not* deleted here; ``scripts/prune_releases.py`` keeps the newest N.
"""

from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import shutil
import subprocess
import sys
from pathlib import Path

ROOT_DIR = Path(__file__).resolve().parent.parent
WEBSITE_DIR = ROOT_DIR / "website"
DOWNLOADS_DIR = WEBSITE_DIR / "downloads"
RELEASES_PATH = WEBSITE_DIR / "releases.json"
HISTORY_PATH = WEBSITE_DIR / "releases-history.json"

# source file name (inside --source) -> (target file name template, slot, label, short label, arch label)
PLATFORM_ARTIFACTS: dict[str, dict] = {
    "windows": {
        "default_source": ROOT_DIR / "build" / "windows" / "dist",
        "files": [
            {
                "source": "ZhuoInputSetup-x64.exe",
                "target": "ZhuoInputSetup-{version}-x64.exe",
                "slot": "primary",
                "label": "下载 Windows 64 位安装包 (.exe)",
                "shortLabel": "Windows x64 .exe",
                "arch": "x64 (含 x86 WoW64)",
            },
            {
                "source": "ZhuoInputSetup-arm64.exe",
                "target": "ZhuoInputSetup-{version}-arm64.exe",
                "slot": "secondary",
                "label": "下载 Windows ARM64 安装包 (.exe)",
                "shortLabel": "Windows ARM64 .exe",
                "arch": "ARM64 (含 x86 WoW64)",
            },
        ],
        "meta": {
            "name": "Windows",
            "status": "available",
            "minOs": "Windows 10 / 11",
            "arch": "x64 + x86 WoW64 / ARM64",
            "mode": "direct",
        },
    },
    "macos": {
        "default_source": ROOT_DIR / "build" / "releases",
        "files": [
            {
                "source": "ZhuoInput-{version}-macOS.dmg",
                "target": "ZhuoInput-{version}-macOS.dmg",
                "slot": "primary",
                "label": "下载 macOS 磁盘映像 (.dmg)",
                "shortLabel": "macOS .dmg",
                "arch": "macOS (arm64)",
            },
            {
                "source": "ZhuoInput-{version}-macOS.pkg",
                "target": "ZhuoInput-{version}-macOS.pkg",
                "slot": "secondary",
                "label": "下载用户安装器 (.pkg)",
                "shortLabel": "macOS .pkg",
                "arch": "macOS (arm64)",
            },
        ],
        "meta": {
            "name": "macOS",
            "status": "available",
            "minOs": "macOS 14.0+",
            "arch": "arm64",
            "mode": "direct",
        },
    },
    "android": {
        "default_source": ROOT_DIR / "build" / "releases",
        "files": [
            {
                "source": "ZhuoInput-{version}-Android.apk",
                "target": "ZhuoInput-{version}-Android.apk",
                "slot": "primary",
                "label": "下载 Android 安装包 (.apk)",
                "shortLabel": "Android .apk",
                "arch": "arm64-v8a + x86_64 (16KB 页对齐)",
            }
        ],
        "meta": {
            "name": "Android",
            "status": "available",
            "minOs": "Android 7.0+ (API 24)",
            "arch": "arm64-v8a + x86_64 (16KB 页对齐)",
            "mode": "direct",
        },
    },
}


def sha256_of(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def file_meta(path: Path, filename: str) -> dict:
    size = path.stat().st_size
    return {
        "filename": filename,
        "url": f"./downloads/{filename}",
        "sizeBytes": size,
        "sizeLabel": f"{size / (1024.0 * 1024.0):.1f} MB",
        "sha256": sha256_of(path),
    }


def load_json(path: Path, default):
    if not path.is_file():
        return default
    return json.loads(path.read_text(encoding="utf-8"))


def write_json(path: Path, data) -> None:
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def current_release_files(releases: dict) -> list[str]:
    names: list[str] = []
    for platform in releases.get("platforms", {}).values():
        for slot in ("primary", "secondary"):
            item = platform.get(slot)
            if item and item.get("filename") and item["filename"] not in names:
                names.append(item["filename"])
    return names


def regenerate_checksums(releases: dict) -> None:
    names = current_release_files(releases)
    lines = []
    for name in names:
        path = DOWNLOADS_DIR / name
        if not path.is_file():
            print(f"[publish] WARNING: {name} missing from {DOWNLOADS_DIR}", file=sys.stderr)
            continue
        lines.append(f"{sha256_of(path)}  {name}")
    (DOWNLOADS_DIR / "SHA256SUMS.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")


def version_key(version: str) -> tuple[int, ...]:
    return tuple(int(part) for part in version.split("."))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", required=True, help="SemVer, e.g. 0.2.1")
    parser.add_argument("--platform", required=True, choices=sorted(PLATFORM_ARTIFACTS))
    parser.add_argument("--source", type=Path, help="directory holding the built artifacts")
    parser.add_argument(
        "--built-at",
        help="override build time (ISO-8601 UTC); defaults to now",
    )
    parser.add_argument(
        "--no-sync",
        action="store_true",
        help="only update JSON/checksums, do not rewrite HTML or run the website check",
    )
    parser.add_argument(
        "--record-only",
        action="store_true",
        help="artifacts are already staged in website/downloads/ (full-release flow)",
    )
    args = parser.parse_args()

    spec = PLATFORM_ARTIFACTS[args.platform]
    source_dir: Path = args.source or spec["default_source"]
    built_at = args.built_at or dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    version = args.version

    DOWNLOADS_DIR.mkdir(parents=True, exist_ok=True)

    staged: dict[str, dict] = {}
    for entry in spec["files"]:
        target_name = entry["target"].format(version=version)
        dst = DOWNLOADS_DIR / target_name
        if args.record_only:
            if not dst.is_file():
                print(f"[publish] ERROR: missing staged artifact {dst}", file=sys.stderr)
                return 1
        else:
            src = source_dir / entry["source"].format(version=version)
            if not src.is_file():
                print(f"[publish] ERROR: missing artifact {src}", file=sys.stderr)
                return 1
            if src.resolve() != dst.resolve():
                shutil.copy2(src, dst)
        meta = file_meta(dst, target_name)
        meta.update(
            {
                "label": entry["label"],
                "shortLabel": entry["shortLabel"],
                "arch": entry["arch"],
            }
        )
        staged[entry["slot"]] = meta
        print(f"[publish] staged {target_name} ({meta['sizeLabel']})")

    releases = load_json(RELEASES_PATH, {"version": version, "platforms": {}})
    platform_block = dict(releases.get("platforms", {}).get(args.platform, {}))
    platform_block.update(spec["meta"])
    platform_block["version"] = version
    for slot, meta in staged.items():
        platform_block[slot] = meta
    releases.setdefault("platforms", {})[args.platform] = platform_block
    releases["version"] = version
    releases["builtAt"] = built_at
    releases["checksumsUrl"] = "./downloads/SHA256SUMS.txt"
    releases["bundleId"] = releases.get("bundleId", "com.youdroid.inputmethod.zhuo")
    write_json(RELEASES_PATH, releases)

    history = load_json(HISTORY_PATH, {"retention": 5, "releases": []})
    history["retention"] = int(history.get("retention", 5))
    entries = [e for e in history.get("releases", []) if e.get("version") != version]
    entry = next(
        (e for e in history.get("releases", []) if e.get("version") == version),
        {"version": version, "builtAt": built_at, "platforms": {}},
    )
    entry["builtAt"] = entry.get("builtAt", built_at)
    entry.setdefault("platforms", {})[args.platform] = [staged[slot] for slot in staged]
    entries.append(entry)
    entries.sort(key=lambda e: (version_key(e["version"]), e.get("builtAt", "")), reverse=True)
    history["releases"] = entries
    history["updatedAt"] = built_at
    write_json(HISTORY_PATH, history)
    print(f"[publish] history now holds {len(entries)} version(s): {', '.join(e['version'] for e in entries)}")

    regenerate_checksums(releases)
    print("[publish] refreshed website/downloads/SHA256SUMS.txt")

    if args.no_sync:
        return 0

    for script in ("sync_website_releases.py", "check_website.py"):
        subprocess.run([sys.executable, str(ROOT_DIR / "scripts" / script)], check=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
