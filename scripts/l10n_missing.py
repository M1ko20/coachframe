#!/usr/bin/env python3
"""Lists UI strings in Swift sources that have no Czech translation in Localizable.xcstrings.

Heuristic: string literals passed to SwiftUI text APIs and String(localized:).
Interpolations are shown as \\(...); map them to %@ / %lld by hand.
"""
import json, re, pathlib, sys

root = pathlib.Path(__file__).resolve().parent.parent
catalog = json.loads((root / "Coachframe/Resources/Localizable.xcstrings").read_text())["strings"]
pattern = re.compile(
    r'(?:Text|Button|Label|Section|Toggle|TextField|navigationTitle|alert|help|accessibilityLabel|'
    r'String\(localized:|label:|message:|prompt:|title:)\s*\(?\s*"((?:[^"\\]|\\.)+)"'
)

def key(literal):
    return re.sub(r'\\\((?:[^()]|\([^()]*\))*\)', '%@', literal)

missing = {}
for path in sorted((root / "Coachframe").rglob("*.swift")):
    if "DebugSeed" in path.name:
        continue
    for line_no, line in enumerate(path.read_text().splitlines(), 1):
        if "verbatim:" in line:
            continue
        for literal in pattern.findall(line):
            k = key(literal)
            if re.fullmatch(r"[a-z0-9]+(\.[a-z0-9]+)+", k):
                continue  # queue labels, identifiers
            if catalog.get(k, {}).get("shouldTranslate") is False:
                continue
            entry = catalog.get(k) or catalog.get(k.replace("%@", "%lld"))
            if not entry or "cs" not in entry.get("localizations", {}):
                missing.setdefault(literal, f"{path.relative_to(root)}:{line_no}")

for literal, where in missing.items():
    print(f"{where}\t{literal}")
sys.exit(1 if missing else 0)
