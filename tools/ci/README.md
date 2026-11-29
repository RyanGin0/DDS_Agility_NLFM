# Offline checks

[Offline CI](../../.github/workflows/offline-checks.yml) runs on PRs targeting main and pushes to main. Its required check, `Offline checks`, succeeds only when all three jobs succeed. The workflow has read-only repository access.

| Job | What it verifies |
|---|---|
| Python offline regressions (Ubuntu) | Host protocol, compiler imports, build wrappers and CI runners. The workflow checks each suite and then discovers the full root suite. Minimums are 48 root tests and 21 waveform compiler tests. The Linux root and wrapper runs must skip exactly the eight WindowsWrapperTests. |
| Native processor regressions (Ubuntu) | GCC and mock lwIP/MMIO. The [report checker](check_native_report.py) requires ten native cases, 24 schema3 vectors and eleven CWQ2 vectors, each exactly once, and hardware status NOT_RUN. |
| Windows build entrypoints | At least 18 tests with zero skips. Uses Git Bash, PowerShell 7 and the Windows PowerShell 5.1 rejection case. Shell scripts must retain LF endings on checkout. |

## Run locally

From the repository root, use the Python 3.12 environment created by `uv sync --project Host --locked`. GUI tests need a display. On a headless Linux runner, prefix the full root test command with `xvfb-run -a`. The workflow lists the exact runner arguments for each job. The following commands exercise the root and compiler suites and validate the native report on Linux.

```sh
python tools/ci/run_unittests.py --start-directory tests --minimum-tests 48 --expected-skips 8 --allow-skip-prefix test_processor_build_entrypoints.WindowsWrapperTests.
python tools/ci/run_unittests.py --start-directory FPGA/tests/python --import-path FPGA/python --minimum-tests 21
native_parent="$(mktemp -d)"
python FPGA/tools/verify_processor.py "$native_parent/results" --cc gcc --vectors audit/vectors
python tools/ci/check_native_report.py "$native_parent/results/verification.json" --vectors audit/vectors
```

On Windows, run the wrapper job in PowerShell 7 with Git for Windows installed.

```powershell
python tools/ci/run_unittests.py --start-directory tests --pattern test_processor_build_entrypoints.py --minimum-tests 18
```

[run_unittests.py](run_unittests.py) rejects empty or undersized suites, errors, failures, unexpected successes, expected failures, and unapproved skips. Review changes to thresholds or skip policy alongside the affected tests. Actions are pinned to full commits in the workflow. Verify upstream changes before updating those pins.

Vivado/Vitis, routed timing, board communication and RF have separate validation requirements. See [contribution guidelines](../../CONTRIBUTING.md) for the applicable checks and [repository rules](../../AGENTS.md) for merge authorization.
