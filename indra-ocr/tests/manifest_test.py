#!/usr/bin/env python3
"""Static checks for the Indra OCR plugin manifest, settings, and translations."""

from __future__ import annotations

import json
import re
import sys
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
failures: list[str] = []


def check(name: str, condition: bool, detail: str = "") -> None:
    if condition:
        print(f"ok   {name}")
    else:
        failures.append(name)
        print(f"FAIL {name}" + (f" -- {detail}" if detail else ""))


manifest = tomllib.loads((ROOT / "plugin.toml").read_text())

for key in ("id", "name", "version", "plugin_api", "author"):
    check(f"manifest: {key}", key in manifest, "missing required field")

check(
    "manifest: version is semver",
    re.fullmatch(r"\d+\.\d+\.\d+", str(manifest.get("version", ""))) is not None,
    str(manifest.get("version")),
)
check(
    "manifest: plugin_api >= 26",
    isinstance(manifest.get("plugin_api"), int) and manifest["plugin_api"] >= 26,
    "the widget reads bar settings with getSetting",
)

widgets = manifest.get("widget", [])
check("manifest: one bar widget", len(widgets) == 1, str(len(widgets)))
widget = widgets[0] if widgets else {}
entry = ROOT / str(widget.get("entry", ""))
check("manifest: widget entry exists", entry.is_file(), str(entry))

settings = widget.get("setting", [])
setting_keys = {item.get("key") for item in settings}
check(
    "settings: unique keys",
    len(setting_keys) == len(settings),
    str(sorted(setting_keys)),
)

scripts = sorted(ROOT.rglob("*.luau"))
source = "\n".join(path.read_text() for path in scripts)

used_keys = set(re.findall(r'getConfig\("([^"]+)"\)', source))
used_keys |= set(re.findall(r'config\("([^"]+)"', source))
used_keys.discard("")
check(
    "settings: every getConfig key is declared",
    used_keys <= setting_keys,
    f"undeclared: {sorted(used_keys - setting_keys)}",
)
check(
    "settings: every declared key is read",
    setting_keys <= used_keys,
    f"unused: {sorted(setting_keys - used_keys)}",
)

module_path = ROOT / "lib" / "indra.luau"
check("module: lib/indra.luau exists", module_path.is_file(), str(module_path))
check(
    "module: widget requires the helper",
    'require("./lib/indra.luau")' in (ROOT / "widget.luau").read_text(),
)

translations = json.loads((ROOT / "translations" / "en.json").read_text())
used_translations = set(re.findall(r'noctalia\.tr\("([^"]+)"', source))
for item in settings:
    for field in ("label_key", "description_key"):
        if field in item:
            used_translations.add(item[field])
    for option in item.get("options", []):
        used_translations.add(option["label_key"])

check(
    "translations: every used key exists",
    used_translations <= set(translations),
    f"missing: {sorted(used_translations - set(translations))}",
)

deps = set(manifest.get("dependencies", []))
check("dependencies: indra-ocr", "indra-ocr" in deps, str(sorted(deps)))
check("dependencies: grim", "grim" in deps, str(sorted(deps)))
check(
    "dependencies: no image library needed",
    "imagemagick" not in deps,
    str(sorted(deps)),
)

check("readme: exists", (ROOT / "README.md").is_file())

if failures:
    print(f"\n{len(failures)} manifest test(s) failed")
    sys.exit(1)

print("\nall manifest checks passed")
