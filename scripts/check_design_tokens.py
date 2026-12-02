#!/usr/bin/env python3
"""Ada tasarım jetonu çıtası: Island/ altında ham `.system(size:` ve `cornerRadius: <sayı>` sayısı
taban değeri aşamaz (ratchet). Düşürürsen `--update` ile tabanı da düşür."""
import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TARGET = ROOT / "Sources/MacMaxxingApp/Island"
BASELINE = ROOT / "scripts/design_tokens_baseline.json"
THEME = "IslandTheme.swift"
PATTERNS = {
    "system_size": re.compile(r"\.system\(size:"),
    "corner_radius": re.compile(r"cornerRadius:\s*[0-9]"),
}


def count():
    totals = {name: 0 for name in PATTERNS}
    for path in sorted(TARGET.rglob("*.swift")):
        if path.name == THEME:
            continue
        text = path.read_text()
        for name, pattern in PATTERNS.items():
            totals[name] += len(pattern.findall(text))
    return totals


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--update", action="store_true", help="tabanı mevcut sayıya indir")
    args = parser.parse_args()
    current = count()
    baseline = json.loads(BASELINE.read_text()) if BASELINE.exists() else None
    if args.update or baseline is None:
        BASELINE.write_text(json.dumps(current, indent=2, sort_keys=True) + "\n")
        print(f"Taban yazıldı: {current}")
        return 0
    failed = False
    for name, value in current.items():
        limit = baseline.get(name, 0)
        if value > limit:
            print(f"HATA: {name} {value} > taban {limit}; IslandTheme jetonlarını kullan.")
            failed = True
        elif value < limit:
            print(f"Bilgi: {name} {value} < taban {limit}; `--update` ile tabanı düşür.")
    if not failed:
        print(f"Tasarım jetonu çıtası geçti: {current}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
