# Offline continuous integration

The workflow in `.github/workflows/offline-checks.yml` runs for every pull
request targeting `main` and every push to `main`. It has no path filters,
deployment, hardware access, secrets, write permission, or merge step.

`Offline checks` is the stable aggregate check name proposed for branch
protection. It runs even when a dependency fails or skips and succeeds only
when all three dependency jobs succeed:

| Job | Scope | Minimum coverage / skips |
| --- | --- | --- |
| Python offline regressions | Host protocol, integrated compiler paths, build-wrapper test doubles, compiler and CI runners | Root: 48 tests, exactly 8 Windows-only skips. Waveform compiler: 21 tests, no skips. |
| Native processor regressions | GCC builds and local mock-based C tests; committed schema3/CWQ2 wire vectors | Exactly 45 distinct suite invocations, hardware `NOT_RUN`. |
| Windows build entrypoints | Source provenance, Bash and PowerShell wrappers with tool test doubles | 18 tests, no skips; PowerShell 7 and Windows PowerShell 5.1 rejection coverage. |

Root test discovery is deliberately repeated after the individual module checks:
module minimums catch deleted coverage, and full discovery picks up newly added
`test*.py` files. The 48 root tests comprise the original 29 plus 19 CI-runner
regressions. Counts are a floor, not permission to delete or disable existing
cases. Review intentional count/skip-policy changes with the corresponding test
changes. Windows execution must not be claimed from the Linux run.

The unittest runner rejects empty or undersized suites, failures, errors,
unexpected successes, expected failures, unapproved skips, the wrong skip count,
and all-skipped results. Only the Linux build-wrapper suite may skip the eight
tests in `test_processor_build_entrypoints.WindowsWrapperTests`.

The native tool creates a new output directory, verifies each committed vector
hash, compiles with warnings treated as errors, and executes ten native/lifecycle
cases plus 24 schema3 and 11 CWQ2 vectors. The report checker then requires the
complete inventory. Historical verification reports are not used as evidence.

## Reproduce on Linux

Use Python 3.12, Git, Bash, and GCC. Run from the repository root. No Python
third-party packages are needed.

```sh
python tools/ci/run_unittests.py --start-directory tests --pattern 'test_ci*.py' --minimum-tests 19
python tools/ci/run_unittests.py --start-directory tests --pattern test_host_protocol.py --minimum-tests 8
python tools/ci/run_unittests.py --start-directory tests --pattern test_integration_layout.py --minimum-tests 3
python tools/ci/run_unittests.py --start-directory tests --pattern test_processor_build_entrypoints.py --minimum-tests 18 --expected-skips 8 --allow-skip-prefix test_processor_build_entrypoints.WindowsWrapperTests.
python tools/ci/run_unittests.py --start-directory tests --minimum-tests 48 --expected-skips 8 --allow-skip-prefix test_processor_build_entrypoints.WindowsWrapperTests.
python tools/ci/run_unittests.py --start-directory waveform_generator/tests/python --import-path waveform_generator/python --minimum-tests 21

# mktemp reserves a new parent; the native verifier requires its output not to exist.
native_parent="$(mktemp -d)"
python waveform_generator/tools/verify_processor.py "$native_parent/results" --cc gcc --vectors audit/vectors
python tools/ci/check_native_report.py "$native_parent/results/verification.json" --vectors audit/vectors
```

On Windows, with Python 3.12, Git for Windows, PowerShell 7, and Windows
PowerShell 5.1 installed:

```powershell
python tools/ci/run_unittests.py --start-directory tests --pattern test_processor_build_entrypoints.py --minimum-tests 18
```

Keep checked-out `.sh` files LF-terminated. The Windows CI job disables Git's
automatic LF-to-CRLF conversion through its job-local Git environment before
checkout; it does not change the user's Git configuration.

## What a green check does not establish

This is offline software coverage. It does **not** run MATLAB, Vivado/Vitis
2025.2, RTL simulation, synthesis, implementation, routed timing, XSA/BIT/ELF
generation, JTAG programming, board or RF measurements. Build-wrapper tests use
test doubles and do not establish a successful proprietary-tool build.
Applicable manual evidence and user acceptance must be recorded separately.
Historical WNS, build identity, timing exceptions, and active/pending bindings
are not changed by these checks.

Green CI is never permission to merge. The owner must still explicitly confirm
the specific PR and its current head after reviewing the checks and applicable
manual evidence. A later push requires fresh checks and fresh confirmation.
This workflow does not implement or replace that human authorization gate.

## Action pins

Official action tag references were read through GitHub before selecting these
full commit pins:

- [actions/checkout v4.3.1](https://api.github.com/repos/actions/checkout/git/ref/tags/v4.3.1): `34e114876b0b11c390a56381ad16ebd13914f8d5`
- [actions/setup-python v5.6.0](https://api.github.com/repos/actions/setup-python/git/ref/tags/v5.6.0): `a26af69be951a213d495a4c3e4e4022e16d87065`

Updating a pin requires reviewing the upstream source/release and validating
the replacement commit, rather than replacing it with a floating tag.
