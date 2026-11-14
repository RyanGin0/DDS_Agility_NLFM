#!/usr/bin/env python3
"""Run offline unittest suites without accepting empty or silently skipped runs."""
import argparse
from pathlib import Path
import sys
import unittest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--start-directory", type=Path, required=True)
    parser.add_argument("--pattern", default="test*.py")
    parser.add_argument("--minimum-tests", type=int, required=True)
    parser.add_argument("--expected-skips", type=int, default=0)
    parser.add_argument("--allow-skip-prefix", action="append", default=[])
    parser.add_argument("--import-path", type=Path, action="append", default=[])
    args = parser.parse_args()
    if args.minimum_tests < 1:
        parser.error("--minimum-tests must be positive")
    if args.expected_skips < 0:
        parser.error("--expected-skips cannot be negative")
    if any(not prefix for prefix in args.allow_skip_prefix):
        parser.error("--allow-skip-prefix cannot be empty")
    for path in reversed(args.import_path):
        sys.path.insert(0, str(path.resolve()))

    suite = unittest.TestLoader().discover(str(args.start_directory.resolve()), args.pattern)
    result = unittest.TextTestRunner(verbosity=2).run(suite)
    problems = []
    if not result.wasSuccessful():
        problems.append("test failures, errors, or unexpected successes occurred")
    if result.testsRun < args.minimum_tests:
        problems.append(f"test count {result.testsRun} is below minimum {args.minimum_tests}")
    if len(result.skipped) != args.expected_skips:
        problems.append(f"skip count {len(result.skipped)} does not match expected {args.expected_skips}")
    for test, reason in result.skipped:
        if not any(test.id().startswith(prefix) for prefix in args.allow_skip_prefix):
            problems.append(f"unexpected skip: {test.id()}: {reason}")
    if result.testsRun - len(result.skipped) <= 0:
        problems.append("no tests executed")
    if result.expectedFailures:
        problems.append("expected failures are not permitted in required CI")
    print(f"CI coverage: tests={result.testsRun} skipped={len(result.skipped)} "
          f"expected_failures={len(result.expectedFailures)}", flush=True)
    for problem in problems:
        print(f"CI FAIL: {problem}", file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
