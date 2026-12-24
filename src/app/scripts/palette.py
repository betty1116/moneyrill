#!/usr/bin/env python3
"""Write the app's colour table from src/web/theme.css, the only place a colour may be written.

Usage (from the repository root):  python3 src/app/scripts/palette.py
"""
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parents[3]
OUT = ROOT / "src/app/MoneyrillKit/Sources/MoneyrillKit/Theme/Palette.swift"


def rgba(value):
    if value.startswith("#"):
        digits = value[1:]
        if len(digits) == 3:
            digits = "".join(c * 2 for c in digits)
        return int(digits + ("ff" if len(digits) == 6 else ""), 16)
    r, g, b, a = [float(x) for x in re.fullmatch(r"rgba\((.*)\)", value)[1].split(",")]
    return (int(r) << 24) | (int(g) << 16) | (int(b) << 8) | round(a * 255)


def block(css, selector):
    start = css.index(f"\n{selector} {{")
    body = css[start : css.index("\n}", start)]
    return {name: value.strip() for name, value in re.findall(r"--([\w-]+):\s*([^;]+);", body)}


def case_name(name):
    head, *rest = name.split("-")
    return head + "".join(part.capitalize() for part in rest)


def main():
    css = (ROOT / "src/web/theme.css").read_text()
    themes = {"dark": block(css, ":root"), "light": block(css, ":root[data-theme='light']")}
    names = [n for n in themes["dark"] if n != "shadow"]  # a shadow list, not a colour
    lines = [
        "// Written by src/app/scripts/palette.py from src/web/theme.css. Do not edit: run the script.",
        "",
        "/// The CSS variables of the web theme, as 0xRRGGBBAA.",
        "public enum ThemeColor: String, CaseIterable, Sendable {",
    ]
    for n in names:
        case = case_name(n)
        lines.append(f"  case {case}" + (f' = "{n}"' if case != n else ""))
    for theme in ("light", "dark"):
        lines += ["", f"  public var {theme}: UInt32 {{", "    switch self {"]
        lines += [f"    case .{case_name(n)}: 0x{rgba(themes[theme][n]):08x}" for n in names]
        lines += ["    }", "  }"]
    lines += ["}", ""]
    OUT.write_text("\n".join(lines))
    print(f"wrote {len(names)} colours")


if __name__ == "__main__":
    main()
