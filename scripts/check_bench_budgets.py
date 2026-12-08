#!/usr/bin/env python3
import json
import sys
from pathlib import Path

BUDGETS = {
    "ttfa": 1500.0,
    "rtf": 0.6,
}
RESULTS = (
    Path(__file__).resolve().parent.parent / "backend" / "benchmarks" / "results.json"
)


def find_violations(results):
    if not isinstance(results, list) or not results:
        return ["no scenarios in results"]
    violations = []
    for entry in results:
        if not isinstance(entry, dict):
            violations.append(f"malformed entry {entry!r}")
            continue
        scenario = entry.get("scenario", "<unnamed>")
        for metric, limit in BUDGETS.items():
            value = entry.get(metric)
            if not isinstance(value, (int, float)):
                violations.append(f"{scenario}: {metric} missing or not a number")
            elif not value > 0:
                violations.append(f"{scenario}: {metric} {value} means no audio")
            elif not value <= limit:
                violations.append(
                    f"{scenario}: {metric} {value:.3f} exceeds budget {limit:g}"
                )
    return violations


def main(path=RESULTS):
    try:
        results = json.loads(Path(path).read_text())
    except (OSError, ValueError) as error:
        print(f"Benchmark budgets: cannot read {path}: {error}", file=sys.stderr)
        return 1
    violations = find_violations(results)
    if violations:
        for line in violations:
            print(f"FAIL {line}", file=sys.stderr)
        return 1
    print(f"Benchmark budgets OK: {len(results)} scenarios within {BUDGETS}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
