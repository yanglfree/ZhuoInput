#!/usr/bin/env python3
"""Verify consistency between website/, releases.json, SHA256SUMS.txt, and scripts."""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT_DIR = Path(__file__).resolve().parent.parent
WEBSITE_DIR = ROOT_DIR / "website"
DOWNLOADS_DIR = WEBSITE_DIR / "downloads"
RELEASES_PATH = WEBSITE_DIR / "releases.json"
HISTORY_PATH = WEBSITE_DIR / "releases-history.json"
INDEX_PATH = WEBSITE_DIR / "index.html"

FORBIDDEN_PATTERNS = [
    ("placeholder word '缺省'", re.compile(r"缺省")),
    ("fake App Store ID", re.compile(r"id6740000000")),
    ("invalid AppGallery URL", re.compile(r"detail\?id=com\.youdroid\.inputmethod\.zhuo")),
    ("overfitted 99.06 metric", re.compile(r"99\.06")),
    ("fabricated sandbox suffix", re.compile(r"卓解码")),
]


def parse_sha256sums(path: Path) -> dict[str, str]:
    mapping: dict[str, str] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line:
            continue
        parts = line.split()
        if len(parts) < 2:
            raise ValueError(f"Malformed SHA256SUMS line: {line}")
        digest, fname = parts[0], parts[-1].lstrip("*")
        mapping[fname] = digest
    return mapping


def main() -> int:
    errors: list[str] = []

    if not RELEASES_PATH.is_file():
        print(f"[check-website] ERROR: missing {RELEASES_PATH}", file=sys.stderr)
        return 1
    if not INDEX_PATH.is_file():
        print(f"[check-website] ERROR: missing {INDEX_PATH}", file=sys.stderr)
        return 1

    releases = json.loads(RELEASES_PATH.read_text(encoding="utf-8"))
    version = releases.get("version")
    if not version:
        errors.append("releases.json missing top-level version")

    sums_path = DOWNLOADS_DIR / "SHA256SUMS.txt"
    sums: dict[str, str] = {}
    if sums_path.is_file():
        sums = parse_sha256sums(sums_path)
    else:
        errors.append(f"Missing {sums_path}")

    index_html = INDEX_PATH.read_text(encoding="utf-8")

    # Check version appears in static HTML
    if version and f"v{version}" not in index_html:
        errors.append(f"website/index.html missing version v{version}")

    # Check direct-download platforms against SHA256SUMS.txt, local installers (if present), and static HTML
    platforms = releases.get("platforms", {})
    manifest_files: set[str] = set()
    for plat_key in ("macos", "windows", "android"):
        plat = platforms.get(plat_key, {})
        if plat.get("status") != "available":
            errors.append(f"platform {plat_key} expected status='available', got {plat.get('status')!r}")
        for slot in ("primary", "secondary"):
            item = plat.get(slot)
            if not item:
                continue
            fname = item.get("filename", "")
            size_label = item.get("sizeLabel", "")
            size_bytes = item.get("sizeBytes")
            sha256 = item.get("sha256", "")

            if not fname or not size_label or not sha256:
                errors.append(f"{plat_key}.{slot} missing filename/sizeLabel/sha256")
                continue

            manifest_files.add(fname)

            if sums and sums.get(fname) != sha256:
                errors.append(
                    f"SHA256 mismatch for {fname}: releases.json={sha256} vs SHA256SUMS.txt={sums.get(fname)}"
                )

            local_file = DOWNLOADS_DIR / fname
            if local_file.is_file():
                actual_size = local_file.stat().st_size
                if actual_size != size_bytes:
                    errors.append(
                        f"sizeBytes mismatch for {fname}: releases.json={size_bytes} vs file={actual_size}"
                    )

            if fname not in index_html:
                errors.append(f"website/index.html missing filename {fname}")
            if size_label not in index_html:
                errors.append(f"website/index.html missing sizeLabel {size_label} for {fname}")
            data_release_key = f"platforms.{plat_key}.{slot}.sizeLabel"
            m_size = re.search(
                rf'data-release="{re.escape(data_release_key)}"[^>]*>([^<]+)<',
                index_html,
            )
            if not m_size:
                errors.append(f"website/index.html missing data-release='{data_release_key}'")
            elif m_size.group(1).strip() != size_label:
                errors.append(
                    f"website/index.html {data_release_key}={m_size.group(1).strip()!r} != {size_label!r}"
                )
            if sha256[:14] not in index_html:
                errors.append(f"website/index.html missing sha256 prefix for {fname}")

    # Release history: drives the "历史版本" block and the retention window.
    history = {}
    if not HISTORY_PATH.is_file():
        errors.append(f"Missing {HISTORY_PATH}")
    else:
        history = json.loads(HISTORY_PATH.read_text(encoding="utf-8"))
        retention = int(history.get("retention", 5))
        entries = history.get("releases", [])
        if retention < 1:
            errors.append("releases-history.json retention must be >= 1")
        if len(entries) > retention:
            errors.append(
                f"releases-history.json holds {len(entries)} versions > retention {retention}; "
                "run scripts/prune_releases.py --yes"
            )
        if entries and version and entries[0].get("version") != version:
            errors.append(
                f"newest history version {entries[0].get('version')!r} != releases.json version {version!r}"
            )
        known_files = set()
        for entry in entries:
            entry_version = entry.get("version", "")
            if not re.fullmatch(r"\d+\.\d+\.\d+", entry_version):
                errors.append(f"history entry has invalid version {entry_version!r}")
            for files in entry.get("platforms", {}).values():
                for item in files:
                    fname = item.get("filename", "")
                    known_files.add(fname)
                    if entry_version and entry_version not in fname:
                        errors.append(
                            f"history file {fname!r} does not carry its version {entry_version!r}"
                        )
                    local = DOWNLOADS_DIR / fname
                    if local.is_file() and item.get("sizeBytes") != local.stat().st_size:
                        errors.append(
                            f"history size mismatch for {fname}: {item.get('sizeBytes')} vs {local.stat().st_size}"
                        )
                    if fname in sums and sums[fname] != item.get("sha256"):
                        errors.append(f"history sha256 mismatch for {fname}")
        if entries and "RELEASE_HISTORY_START" in index_html:
            for entry in entries[: int(history.get("retention", 5))]:
                if f"v{entry.get('version')}" not in index_html:
                    errors.append(
                        f"website/index.html history block missing v{entry.get('version')}"
                    )

    # Every static download link must be a published artifact (no stale filenames).
    published = manifest_files | known_files
    for href in re.findall(r'(?<![\w-])href="\./downloads/([^"]+)"', index_html):
        if href in ("SHA256SUMS.txt",):
            continue
        if href not in published:
            errors.append(f"website/index.html links to unpublished download {href!r}")

    # Check store platforms
    for plat_key in ("ios", "harmonyos"):
        plat = platforms.get(plat_key, {})
        status = plat.get("status")
        store_url = plat.get("storeUrl")
        if status == "coming_soon":
            if store_url is not None:
                errors.append(f"{plat_key} is coming_soon so storeUrl must be null, got {store_url!r}")
            card_id = "dl-ios-store" if plat_key == "ios" else "dl-harmony-store"
            if re.search(rf'<a\b[^>]*id="{card_id}"', index_html):
                errors.append(f"website/index.html has clickable <a> for coming_soon platform {plat_key}")
        elif status == "available":
            if not isinstance(store_url, str) or not store_url.startswith("https://"):
                errors.append(f"{plat_key} is available so storeUrl must be an https:// URL")
        else:
            errors.append(f"{plat_key} has invalid status {status!r}")

    # Forbidden string scan
    scan_targets = list(WEBSITE_DIR.glob("*.html")) + list(WEBSITE_DIR.glob("*.js")) + [
        RELEASES_PATH,
        ROOT_DIR / "scripts" / "package_releases.sh",
    ]
    for target in scan_targets:
        if not target.is_file():
            continue
        text = target.read_text(encoding="utf-8")
        for label, pat in FORBIDDEN_PATTERNS:
            if pat.search(text):
                errors.append(f"Forbidden {label} found in {target.relative_to(ROOT_DIR)}")

    # Ensure obsolete releases-data.js / FALLBACK_RELEASES are gone
    if (WEBSITE_DIR / "releases-data.js").exists():
        errors.append("website/releases-data.js should be removed (releases.json is single source)")
    app_js = WEBSITE_DIR / "app.js"
    if app_js.is_file():
        app_text = app_js.read_text(encoding="utf-8")
        if "FALLBACK_RELEASES" in app_text:
            errors.append("website/app.js still contains FALLBACK_RELEASES")
        app_code = re.sub(r"/\*.*?\*/", "", app_text, flags=re.DOTALL)
        if re.search(r"\b(?:new\s+Function|Function|eval)\s*\(", app_code):
            errors.append("website/app.js must not use Function() or eval() under strict CSP")

    for required_file in ("_headers", "robots.txt", "sitemap.xml", "404.html", "theme-init.js", "shuangpin.json"):
        if not (WEBSITE_DIR / required_file).is_file():
            errors.append(f"Missing required website file: website/{required_file}")

    # Optional checks once Batch B/C files exist
    screens_dir = WEBSITE_DIR / "assets" / "screens"
    if screens_dir.is_dir():
        for img in screens_dir.iterdir():
            if img.suffix.lower() in {".webp", ".avif", ".png", ".jpg"}:
                if img.stat().st_size > 200 * 1024:
                    errors.append(
                        f"Screenshot {img.relative_to(ROOT_DIR)} exceeds 200 KB ({img.stat().st_size} bytes)"
                    )

    shuangpin_json = WEBSITE_DIR / "shuangpin.json"
    if shuangpin_json.is_file():
        sp_data = json.loads(shuangpin_json.read_text(encoding="utf-8"))
        schemas = sp_data.get("schemas", {})
        for expected_schema in ("xiaohe", "ziranma", "sogou", "microsoft", "zhinengabc"):
            if expected_schema not in schemas:
                errors.append(f"shuangpin.json missing schema {expected_schema}")
            elif not schemas[expected_schema].get("zeroInitialRule"):
                errors.append(f"shuangpin.json schema {expected_schema} missing zeroInitialRule")

    if errors:
        for err in errors:
            print(f"[check-website] ERROR: {err}", file=sys.stderr)
        return 1

    print(f"[check-website] OK: website matches releases.json v{version} and SHA256SUMS.txt")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
