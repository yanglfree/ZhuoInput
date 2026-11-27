#!/usr/bin/env python3
"""Synchronize static HTML pages under website/ from website/releases.json."""

from __future__ import annotations

import html
import json
import re
from pathlib import Path

ROOT_DIR = Path(__file__).resolve().parent.parent
WEBSITE_DIR = ROOT_DIR / "website"
RELEASES_PATH = WEBSITE_DIR / "releases.json"


def lookup_path(data: dict, dotted: str):
    cur = data
    for part in dotted.split("."):
        if isinstance(cur, dict) and part in cur:
            cur = cur[part]
        else:
            return None
    return cur


def format_built_at(raw: str) -> str:
    return raw.replace("T", " ").replace("Z", " UTC")


def format_short_hash(sha256: str) -> str:
    return f"SHA256: {sha256[:16]}…" if sha256 else "SHA256: 待生成"


def build_checksum_rows(data: dict) -> str:
    p = data.get("platforms", {})
    entries = []
    if p.get("macos", {}).get("primary"):
        entries.append((p["macos"]["primary"], f"macOS ({p['macos'].get('arch', 'arm64')})"))
    if p.get("macos", {}).get("secondary"):
        entries.append((p["macos"]["secondary"], f"macOS ({p['macos'].get('arch', 'arm64')})"))
    if p.get("windows", {}).get("primary"):
        entries.append(
            (p["windows"]["primary"], p["windows"]["primary"].get("arch", "Windows x64"))
        )
    if p.get("windows", {}).get("secondary"):
        entries.append(
            (p["windows"]["secondary"], p["windows"]["secondary"].get("arch", "Windows ARM64"))
        )
    if p.get("android", {}).get("primary"):
        entries.append((p["android"]["primary"], p["android"].get("arch", "Android")))

    rows = []
    for item, arch in entries:
        filename = html.escape(item["filename"])
        url = html.escape(item["url"])
        size_label = html.escape(item["sizeLabel"])
        sha = item.get("sha256", "")
        sha_escaped = html.escape(sha)
        short_hash = html.escape(f"{sha[:14]}…{sha[-8:]}" if sha else "待生成")
        arch_escaped = html.escape(arch)
        rows.append(
            "                <tr>\n"
            f'                  <td><a class="inline-link" href="{url}" download>{filename}</a></td>\n'
            f"                  <td>{arch_escaped}</td>\n"
            f"                  <td><code>{size_label}</code></td>\n"
            f'                  <td class="checksum-hash" title="{sha_escaped}">{short_hash}</td>\n'
            f'                  <td><button class="copy-mini-btn" type="button" data-copy-text="{sha_escaped}">复制 SHA256</button></td>\n'
            "                </tr>"
        )
    return "\n".join(rows)


def replace_attr_and_text_markers(content: str, data: dict) -> str:
    ver = data["version"]
    ver_tag = f"v{ver}"

    # Update version pills & data-version spans
    content = re.sub(
        r'(<[^>]*\bdata-version\b[^>]*>)([^<]*)(</[^>]+>)',
        lambda m: f"{m.group(1)}{ver_tag}{m.group(3)}",
        content,
    )

    # Update elements with data-release="dot.path"
    def repl_text(m: re.Match) -> str:
        open_tag, inner, close_tag = m.group(1), m.group(2), m.group(3)
        path_m = re.search(r'data-release="([^"]+)"', open_tag)
        if not path_m:
            return m.group(0)
        key = path_m.group(1)
        val = lookup_path(data, key)
        if val is None:
            return m.group(0)
        if key == "builtAt":
            val = format_built_at(str(val))
        return f"{open_tag}{html.escape(str(val))}{close_tag}"

    content = re.sub(
        r'(<[a-zA-Z0-9]+\b[^>]*\bdata-release="[^"]+"[^>]*>)(.*?)(</[a-zA-Z0-9]+>)',
        repl_text,
        content,
        flags=re.DOTALL,
    )

    # Update elements with data-release-hash="dot.path"
    def repl_hash(m: re.Match) -> str:
        open_tag, _, close_tag = m.group(1), m.group(2), m.group(3)
        path_m = re.search(r'data-release-hash="([^"]+)"', open_tag)
        if not path_m:
            return m.group(0)
        val = lookup_path(data, path_m.group(1))
        if val is None:
            return m.group(0)
        return f"{open_tag}{html.escape(format_short_hash(str(val)))}{close_tag}"

    content = re.sub(
        r'(<[a-zA-Z0-9]+\b[^>]*\bdata-release-hash="[^"]+"[^>]*>)(.*?)(</[a-zA-Z0-9]+>)',
        repl_hash,
        content,
        flags=re.DOTALL,
    )

    # Update href attributes on elements with data-release-href="dot.path"
    def repl_href(m: re.Match) -> str:
        tag = m.group(0)
        path_m = re.search(r'data-release-href="([^"]+)"', tag)
        if not path_m:
            return tag
        val = lookup_path(data, path_m.group(1))
        if not val:
            return tag
        return re.sub(r'href="[^"]*"', f'href="{html.escape(str(val))}"', tag)

    content = re.sub(r'<a\b[^>]*\bdata-release-href="[^"]+"[^>]*>', repl_href, content)

    # Update og:title / twitter:title / JSON-LD softwareVersion if present
    content = re.sub(
        r'(<meta\s+(?:property="og:title"|name="twitter:title")\s+content="[^"]*?\bv)\d+\.\d+\.\d+([^"]*")',
        rf"\g<1>{ver}\g<2>",
        content,
    )
    content = re.sub(
        r'("softwareVersion"\s*:\s*")\d+\.\d+\.\d+(")',
        rf"\g<1>{ver}\g<2>",
        content,
    )

    # Update versioned static CSS/JS query parameters
    content = re.sub(
        r'((?:\./|/)(?:styles\.css|app\.js|theme-init\.js))(?:\?v=[^"\']*)?',
        rf"\1?v={ver}",
        content,
    )

    # Replace static checksum table rows if markers exist
    marker_re = re.compile(
        r"(<!-- RELEASE_CHECKSUMS_START -->).*?(<!-- RELEASE_CHECKSUMS_END -->)",
        re.DOTALL,
    )
    if marker_re.search(content):
        rows_html = build_checksum_rows(data)
        content = marker_re.sub(
            rf"\1\n{rows_html}\n                \2",
            content,
        )

    return content


def main() -> int:
    data = json.loads(RELEASES_PATH.read_text(encoding="utf-8"))
    for html_path in sorted(WEBSITE_DIR.glob("*.html")):
        original = html_path.read_text(encoding="utf-8")
        updated = replace_attr_and_text_markers(original, data)
        if updated != original:
            html_path.write_text(updated, encoding="utf-8")
            print(f"[sync-website] updated {html_path.relative_to(ROOT_DIR)}")
        else:
            print(f"[sync-website] {html_path.relative_to(ROOT_DIR)} already in sync")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
