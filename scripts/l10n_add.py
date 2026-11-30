#!/usr/bin/env python3
"""Adds Czech translations to Localizable.xcstrings: reads a JSON object {"English key": "Czech text"} from stdin."""
import json, pathlib, sys

path = pathlib.Path(__file__).resolve().parent.parent / "Coachframe/Resources/Localizable.xcstrings"
catalog = json.loads(path.read_text())
for key, value in json.load(sys.stdin).items():
    entry = catalog["strings"].setdefault(key, {})
    entry.setdefault("localizations", {})["cs"] = {"stringUnit": {"state": "translated", "value": value}}
catalog["strings"] = dict(sorted(catalog["strings"].items(), key=lambda kv: kv[0].lower()))
path.write_text(json.dumps(catalog, ensure_ascii=False, indent=2) + "\n")
