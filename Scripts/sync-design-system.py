#!/usr/bin/env python3
"""Make the exported design system usable outside the private artifact.

After copying the artifact's files into Design/DesignSystem, run this from the
repository root. It:

- compiles tokens.css from tokens.json, which the artifact's page otherwise
  generates, and adds a prefers-color-scheme block so previews follow the
  system appearance outside the artifact, where nothing sets data-theme;
- links tokens.css and components/bundle.css from every component preview,
  which the artifact's preview frame otherwise supplies;
- rewrites /_blob/<id> image URLs, which only the artifact serves, to the
  exported copies under assets/, using manifest.json when the export has one.

`--check` changes nothing and exits non-zero when the folder is out of sync.
"""
import argparse
import json
import re
import sys
import urllib.parse
from pathlib import Path

ROOT = Path("Design/DesignSystem")
STYLE_LINKS = '<link rel="stylesheet" href="../../tokens.css"><link rel="stylesheet" href="../bundle.css">'
LENGTH_FAMILIES = ("spacing", "radius", "size", "opacity")


def color_value(value):
    alias = re.fullmatch(r"\{([A-Za-z0-9][A-Za-z0-9_.-]*)\}", value)
    return f"var(--{alias.group(1)})" if alias else value


def css_length(value):
    return f"{value}px" if isinstance(value, (int, float)) else str(value)


def block(selector, declarations, indent=""):
    inner = "".join(f"{indent}  {name}: {value};\n" for name, value in declarations)
    return f"{indent}{selector} {{\n{inner}{indent}}}\n"


def compiled_tokens(tokens):
    themes = [theme["id"] for theme in tokens["color"]["themes"]]
    first = themes[0]

    def colors_for(theme):
        out = []
        for token in tokens["color"]["tokens"]:
            value = token["value"]
            if isinstance(value, dict):
                value = value.get(theme, value.get(first))
            elif theme != first:
                continue
            out.append((f"--{token['name']}", color_value(value)))
        return out

    parts = [f"/* {tokens['name']} — generated from tokens.json by Scripts/sync-design-system.py */\n"]
    parts.append(block(f':root, [data-theme="{first}"]', colors_for(first)))
    for theme in themes[1:]:
        parts.append(block(f'[data-theme="{theme}"]', colors_for(theme)))
    shared = [(f"--{token['name']}", css_length(token["value"]))
              for family in LENGTH_FAMILIES
              for token in tokens.get(family, {}).get("tokens", [])]
    shared += [(f"--font-{key}", stack) for key, stack in tokens["type"]["families"].items()]
    parts.append(block(":root", shared))
    for group in tokens["type"]["groups"]:
        for style in group["styles"]:
            family = style.get("family", group["family"])
            parts.append(block(f".{style['name']}", [
                ("font-family", f"var(--font-{family})"),
                ("font-size", css_length(style["fontSize"])),
                ("line-height", str(style["lineHeight"])),
                ("font-weight", str(style["fontWeight"])),
            ]))
    for theme in themes[1:]:
        if theme in ("light", "dark"):
            parts.append(f"@media (prefers-color-scheme: {theme}) {{\n"
                         + block(":root:not([data-theme])", colors_for(theme), "  ") + "}\n")
    return "".join(parts)


def blob_targets():
    manifest = ROOT / "manifest.json"
    if not manifest.is_file():
        return {}
    return {record["id"]: record["path"]
            for group in json.loads(manifest.read_text()).get("assetGroups", [])
            for record in group.get("files", [])}


def synced_preview(path, text, targets):
    if STYLE_LINKS not in text:
        charset = '<meta charset="utf-8">'
        if charset in text:
            text = text.replace(charset, charset + STYLE_LINKS, 1)
        elif "<head>" in text:
            text = text.replace("<head>", "<head>" + charset + STYLE_LINKS, 1)
        else:
            marker, _, body = text.partition("\n")
            text = marker + "\n" + STYLE_LINKS + "\n" + body

    def rewrite(match):
        target = targets.get(match.group(1))
        if target is None or not (ROOT / target).is_file():
            raise SystemExit(f"{path}: /_blob/{match.group(1)} is not an exported file in manifest.json")
        return urllib.parse.quote(f"../../{target}")

    return re.sub(r"/_blob/([0-9a-f]{32})", rewrite, text)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--check", action="store_true", help="report files that are out of sync without changing them")
    args = parser.parse_args()
    for required in ("tokens.json", "components/bundle.css"):
        if not (ROOT / required).is_file():
            raise SystemExit(f"missing {ROOT / required}; copy the design system's files into {ROOT} first")
    tokens_css = ROOT / "tokens.css"
    wanted = {tokens_css: compiled_tokens(json.loads((ROOT / "tokens.json").read_text()))}
    targets = blob_targets()
    for path in sorted(ROOT.glob("components/*/preview.html")):
        wanted[path] = synced_preview(path, path.read_text(), targets)
    stale = [path for path, text in wanted.items() if not path.is_file() or path.read_text() != text]
    if args.check:
        for path in stale:
            print(f"out of sync: {path}")
        return 1 if stale else 0
    for path in stale:
        path.write_text(wanted[path])
        print(f"updated {path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
