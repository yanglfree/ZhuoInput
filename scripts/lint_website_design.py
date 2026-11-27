#!/usr/bin/env python3
"""Design-system lint for website/ (the "paper & ink" visual system).

Enforces the rules documented at the top of website/styles.css:

* font-size only through --fs-* and at most 8 distinct steps
* border-radius only through --r-* (3 steps)
* box-shadow only through --shadow-float, at most 3 declarations
* hard-coded colours only inside the token / candidate-skin blocks
* font-weight never 700+
* padding / margin / gap only through --sp-* (plus 0 / auto)
* no decorative backgrounds, kickers, gradient buttons, fake window chrome,
  Unicode icons or inline styles (CSP)
* <code> and monospace are rationed

Exit code 1 on any violation.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WEBSITE = ROOT / "website"
CSS_PATH = WEBSITE / "styles.css"

TOKEN_BLOCK_SELECTORS = (
    ":root",
    '[data-theme="dark"]',
    "#candidate-panel",
)
# Candidate-window skins are product content, not page chrome: their colours are
# allowed to live inside the component that demos them.
DEMO_PREFIX = "#candidate-panel"

ALLOWED_RADII = {"var(--r-sm)", "var(--r-md)", "var(--r-full)"}
ALLOWED_SHADOWS = {"var(--shadow-float)", "none"}
SPACING_PROPS = {
    "padding",
    "padding-inline",
    "padding-inline-start",
    "padding-inline-end",
    "padding-block",
    "padding-block-start",
    "padding-block-end",
    "padding-top",
    "padding-right",
    "padding-bottom",
    "padding-left",
    "margin",
    "margin-inline",
    "margin-inline-start",
    "margin-inline-end",
    "margin-block",
    "margin-block-start",
    "margin-block-end",
    "margin-top",
    "margin-right",
    "margin-bottom",
    "margin-left",
    "gap",
    "row-gap",
    "column-gap",
}

DECL_RE = re.compile(r"^([a-z-]+)\s*:\s*(.+?);\s*$")
HEX_RE = re.compile(r"#[0-9a-fA-F]{3,8}\b")
TOKEN_REF_RE = re.compile(r"^var\(--(fs|sp)-[a-z0-9-]+\)$")

HTML_FORBIDDEN = [
    (r"page-grain", "decorative grain layer"),
    (r"section-kicker", "monospace uppercase kicker"),
    (r"class=\"[^\"]*\b(seal-tag|meta-tag|eyebrow-row|title-accent|window-dots|feature-index|status-pill|btn-primary)\b", "forbidden landing-page pattern"),
    (r"style=\"", "inline style attribute (blocked by CSP)"),
    (r"<style", "inline <style> element (blocked by CSP)"),
    (r"[☀☾↓↑↗★☆]", "Unicode glyph used as an icon"),
]

CSS_FORBIDDEN = [
    (r"radial-gradient", "radial glow"),
    (r"repeating-(linear|radial)-gradient", "decorative pattern"),
    (r"page-grain", "decorative grain layer"),
    (r"text-transform\s*:\s*uppercase", "uppercase kicker"),
    (r"letter-spacing\s*:\s*0\.0[5-9]", "wide-tracked kicker"),
    (r"background-image", "decorative background"),
    (r"linear-gradient", "gradient fill"),
    (r"translateY\(-[0-9]px\)", "hover lift"),
    (r"filter\s*:\s*blur", "decorative blur"),
]

# Gradient/backdrop usage that *is* allowed: the sticky header material and the
# candidate-window demo. Everything else must stay flat.
ALLOWED_GRADIENT_OWNERS = ("#candidate-panel",)

MIN_CONTRAST = 4.5


def parse_blocks(css: str):
    """Yield (line_no, text, in_token_block, in_demo_block) for each line."""
    allowed = False
    demo = False
    depth = 0
    for idx, line in enumerate(css.splitlines(), start=1):
        stripped = line.strip()
        if not allowed and any(stripped.startswith(sel) for sel in TOKEN_BLOCK_SELECTORS):
            allowed = True
            demo = stripped.startswith(DEMO_PREFIX)
            depth = 0
        if allowed:
            depth += line.count("{") - line.count("}")
            yield idx, line, True, demo
            if depth <= 0 and ("{" in line or stripped == "}"):
                allowed = False
                demo = False
            continue
        yield idx, line, False, False


def lint_css(errors: list[str], metrics: dict[str, object]) -> None:
    css = CSS_PATH.read_text(encoding="utf-8")
    font_sizes: set[str] = set()
    radii: set[str] = set()
    shadows = 0
    hex_outside: list[str] = []
    ui_hex: dict[str, set[str]] = {"light": set(), "dark": set()}
    theme = "light"

    for line_no, line, in_tokens, in_demo in parse_blocks(css):
        if line.strip() == '[data-theme="dark"] {':
            theme = "dark"

        if not in_tokens:
            for pattern, label in CSS_FORBIDDEN:
                if re.search(pattern, line):
                    errors.append(f"styles.css:{line_no}: {label} ({line.strip()})")

        for match in HEX_RE.finditer(line):
            if not in_tokens:
                hex_outside.append(f"styles.css:{line_no}: {match.group(0)}")
            elif not in_demo and "--skin-" not in line:
                # Skin swatch colours belong to the candidate-window demo.
                ui_hex[theme].add(match.group(0).lower())

        m = DECL_RE.match(line.strip())
        if not m:
            continue
        prop, value = m.group(1), m.group(2).strip()

        if prop == "font-size":
            if not value.startswith("var(--fs-"):
                errors.append(f"styles.css:{line_no}: font-size must use --fs-* ({value})")
            else:
                font_sizes.add(value)

        elif prop == "border-radius":
            for part in value.split():
                if part not in ALLOWED_RADII:
                    errors.append(f"styles.css:{line_no}: border-radius {part} not in --r-*")
                radii.add(part)

        elif prop == "box-shadow":
            shadows += 1
            if value not in ALLOWED_SHADOWS:
                errors.append(f"styles.css:{line_no}: box-shadow must be --shadow-float ({value})")

        elif prop == "font-weight":
            try:
                weight = int(value)
            except ValueError:
                errors.append(f"styles.css:{line_no}: font-weight must be a number ({value})")
                continue
            if weight > 600 or weight < 400:
                errors.append(f"styles.css:{line_no}: font-weight {weight} outside 400/500/600")

        elif prop in SPACING_PROPS:
            for part in value.split():
                if part in {"0", "auto"} or TOKEN_REF_RE.match(part):
                    continue
                if part.startswith("var(--sp-"):
                    continue
                errors.append(f"styles.css:{line_no}: {prop} value {part!r} is not a --sp-* token")

    if len(font_sizes) > 8:
        errors.append(f"styles.css: {len(font_sizes)} distinct --fs-* steps > 8")
    if len(radii) > 3:
        errors.append(f"styles.css: {len(radii)} distinct radii > 3")
    if shadows > 3:
        errors.append(f"styles.css: {shadows} box-shadow declarations > 3")
    if hex_outside:
        errors.extend(f"hard-coded colour outside tokens: {item}" for item in hex_outside)
    for mode, colours in ui_hex.items():
        if len(colours) > 10:
            errors.append(f"styles.css: {len(colours)} UI colours in {mode} theme > 10")

    mono = len(re.findall(r"font-mono", css))
    if mono > 3:
        errors.append(f"styles.css: font-mono referenced {mono} times > 3")

    metrics.update(
        font_sizes=sorted(font_sizes),
        radii=sorted(radii),
        shadows=shadows,
        ui_colours={k: sorted(v) for k, v in ui_hex.items()},
        mono=mono,
    )


def lint_html(errors: list[str], metrics: dict[str, object]) -> None:
    pages = sorted(WEBSITE.glob("*.html"))
    if not pages:
        errors.append("website/*.html: no pages found")
        return

    for page in pages:
        text = page.read_text(encoding="utf-8")
        rel = page.relative_to(ROOT)
        for pattern, label in HTML_FORBIDDEN:
            for m in re.finditer(pattern, text):
                line = text.count("\n", 0, m.start()) + 1
                errors.append(f"{rel}:{line}: {label} ({m.group(0)[:40]})")
        if "styles.css" not in text:
            errors.append(f"{rel}: missing styles.css link")
        if "theme-init.js" not in text:
            errors.append(f"{rel}: missing theme-init.js")

    index = INDEX = WEBSITE / "index.html"
    code_tags = len(re.findall(r"<code\b", INDEX.read_text(encoding="utf-8")))
    if code_tags > 8:
        errors.append(f"website/index.html: {code_tags} <code> tags > 8")

    metrics.update(pages=len(pages), index_code_tags=code_tags)


def lint_js(errors: list[str]) -> None:
    app = WEBSITE / "app.js"
    text = app.read_text(encoding="utf-8")
    for pattern, label in HTML_FORBIDDEN:
        if label == "inline style attribute (blocked by CSP)":
            continue
        for m in re.finditer(pattern, text):
            line = text.count("\n", 0, m.start()) + 1
            errors.append(f"website/app.js:{line}: {label} ({m.group(0)[:40]})")


def main() -> int:
    errors: list[str] = []
    metrics: dict[str, object] = {}

    if not CSS_PATH.is_file():
        print(f"[design-lint] ERROR: missing {CSS_PATH}", file=sys.stderr)
        return 1

    lint_css(errors, metrics)
    lint_html(errors, metrics)
    lint_js(errors)

    if errors:
        for err in errors:
            print(f"[design-lint] ERROR: {err}", file=sys.stderr)
        return 1

    print("[design-lint] OK")
    print(f"  pages            : {metrics.get('pages')}")
    print(f"  font sizes       : {', '.join(metrics.get('font_sizes', []))}")
    print(f"  radii            : {', '.join(metrics.get('radii', []))}")
    print(f"  box-shadow decls : {metrics.get('shadows')}")
    print(f"  <code> in index  : {metrics.get('index_code_tags')}")
    print(f"  font-mono refs   : {metrics.get('mono')}")
    for mode, colours in (metrics.get("ui_colours") or {}).items():
        print(f"  {mode} UI colours : {len(colours)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
