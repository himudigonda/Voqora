#!/usr/bin/env python3
import json
import tempfile
from pathlib import Path

from check_bench_budgets import BUDGETS, find_violations, main

PASSING = [
    {"scenario": "1_Short_Many", "ttfa": 812.4, "rtf": 0.41},
    {"scenario": "6_Long_Few", "ttfa": BUDGETS["ttfa"], "rtf": BUDGETS["rtf"]},
]
OVER = [
    {"scenario": "1_Short_Many", "ttfa": 812.4, "rtf": 0.41},
    {"scenario": "5_Long_Many", "ttfa": 1620.0, "rtf": 0.44},
    {"scenario": "7_Mixed_Bag", "ttfa": 900.0, "rtf": 0.73},
]


def write_results(directory, name, results):
    path = directory / name
    path.write_text(json.dumps(results))
    return path


def test_passing_results_exit_zero(directory):
    path = write_results(directory, "pass.json", PASSING)
    assert main(path) == 0
    assert find_violations(PASSING) == []


def test_over_budget_results_exit_one_and_name_each_scenario(directory):
    path = write_results(directory, "over.json", OVER)
    assert main(path) == 1
    violations = find_violations(OVER)
    assert len(violations) == 2, violations
    assert any(line.startswith("5_Long_Many: ttfa") for line in violations)
    assert any(line.startswith("7_Mixed_Bag: rtf") for line in violations)
    assert not any(line.startswith("1_Short_Many") for line in violations)


def test_missing_results_file_exits_one(directory):
    assert main(directory / "absent.json") == 1


def test_empty_results_exit_one(directory):
    path = write_results(directory, "empty.json", [])
    assert main(path) == 1


def test_a_scenario_that_produced_no_audio_fails(directory):
    silent = [{"scenario": "3_Silent", "ttfa": 0, "rtf": 0}]
    path = write_results(directory, "silent.json", silent)
    assert main(path) == 1
    assert len(find_violations(silent)) == 2


def run_all():
    tests = [value for name, value in globals().items() if name.startswith("test_")]
    for test in tests:
        with tempfile.TemporaryDirectory() as directory:
            test(Path(directory))
        print(f"ok {test.__name__}")


if __name__ == "__main__":
    run_all()
