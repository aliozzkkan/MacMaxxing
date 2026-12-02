#!/usr/bin/env python3
"""Ratchet for Swift code health.

Counts risky constructs and oversized files under Sources/ and compares them
with scripts/quality_baseline.json. Numbers may only go down: any increase, any
new file above the line limit, or any listed file that grew fails the check.

Usage:
  check_swift_quality.py            # verify against the baseline
  check_swift_quality.py --update   # rewrite the baseline (only ever lowers it
                                    # unless --allow-increase is given)
"""
import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BASELINE = ROOT / "scripts" / "quality_baseline.json"
PATTERNS = {
    "unchecked_sendable": "@unchecked Sendable",
    "nonisolated_unsafe": "nonisolated(unsafe)",
    "dispatch_semaphore": "DispatchSemaphore",
}
DEFAULT_LINE_LIMIT = 800


def swift_files(root):
    return sorted((root / "Sources").rglob("*.swift"))


def measure(root):
    counts = {key: 0 for key in PATTERNS}
    sizes = {}
    for path in swift_files(root):
        text = path.read_text(encoding="utf-8", errors="replace")
        for key, needle in PATTERNS.items():
            counts[key] += text.count(needle)
        sizes[path.relative_to(root).as_posix()] = text.count("\n") + (0 if text.endswith("\n") or not text else 1)
    return counts, sizes


def check(root, baseline):
    counts, sizes = measure(root)
    limit = baseline.get("line_limit", DEFAULT_LINE_LIMIT)
    allowed_sizes = baseline.get("oversized_files", {})
    errors = []
    for key, value in counts.items():
        allowed = baseline.get("counts", {}).get(key, 0)
        if value > allowed:
            errors.append(f"{key}: {value} occurrences exceed the baseline of {allowed}")
    for name, lines in sizes.items():
        if lines <= limit:
            continue
        if name not in allowed_sizes:
            errors.append(f"{name}: {lines} lines exceed the {limit}-line limit")
        elif lines > allowed_sizes[name]:
            errors.append(f"{name}: grew to {lines} lines (baseline {allowed_sizes[name]})")
    return errors, counts, sizes


def build_baseline(counts, sizes, limit):
    return {
        "line_limit": limit,
        "counts": counts,
        "oversized_files": {name: lines for name, lines in sorted(sizes.items()) if lines > limit},
    }


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--update", action="store_true", help="rewrite the baseline from the current tree")
    parser.add_argument("--allow-increase", action="store_true", help="with --update, permit numbers to rise")
    parser.add_argument("--root", type=Path, default=ROOT)
    args = parser.parse_args(argv)
    baseline_path = args.root / "scripts" / "quality_baseline.json"
    baseline = json.loads(baseline_path.read_text()) if baseline_path.exists() else {}
    errors, counts, sizes = check(args.root, baseline)
    if args.update:
        if errors and baseline and not args.allow_increase:
            print("Refusing to raise the baseline:\n  " + "\n  ".join(errors), file=sys.stderr)
            return 1
        data = build_baseline(counts, sizes, baseline.get("line_limit", DEFAULT_LINE_LIMIT))
        baseline_path.write_text(json.dumps(data, indent=2) + "\n")
        print(f"Baseline written to {baseline_path}")
        return 0
    if errors:
        print("Swift quality ratchet failed:\n  " + "\n  ".join(errors), file=sys.stderr)
        print("Lower the numbers (preferred) or justify an increase in review, then rerun with --update --allow-increase.",
              file=sys.stderr)
        return 1
    print("Swift quality ratchet OK: " + ", ".join(f"{k}={v}" for k, v in counts.items()))
    return 0


if __name__ == "__main__":
    sys.exit(main())
