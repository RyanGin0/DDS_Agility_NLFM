# Software reproduction verification, 2026-11-13

This is an offline software/platform probe, not a deployable firmware release.
No board, JTAG target, TCP device endpoint, oscilloscope, or RF output was used.

## Results

- Python: **50/50** passed. The original 32 are 11 root host/layout tests and
  21 compiler tests. This change adds 18 build-entrypoint tests, so the root
  discovery now runs 29 tests and compiler discovery runs 21.
- Native C: **45/45** invocations passed with mock lwIP/MMIO and the committed
  schema3/CWQ2 vectors. This is not an ARM target build or physical TCP test.
- MATLAB: **14/14** current host transport/lifecycle tests passed.
- MATLAB selfcheck: `OFFLINE_CHECK_PASS`, with actual offline CW, LFM, NLFM,
  256-point HOP and global 6.5–11.5 GHz NLFM compilation. No hardware exchanges.
- Actual Vitis **2025.2**, SW Build **6295257**: PlatformProbe completed with
  process exit **0**, platform/application return **0**, and
  `VITIS_2025_2_PLATFORM_PROBE_BUILD_PASS`.

Test host: Windows, PowerShell 7.6.9, repository CPython 3.12.15,
MATLAB 26.2.0.3386108 (R2026b). Vitis itself used its supplied Python 3.13.0.
The Windows build wrapper requires PowerShell 7; Windows PowerShell 5.1 is
explicitly rejected before tools or output creation. `start_lab` is unchanged.

## Commands actually exercised

The commands below used the repository layout of November 13 and fresh output directories. For the current tree, use the [build and test entry points](../README.md).

```powershell
$Python = (Resolve-Path 'app/runtime/python/python.exe').Path
& $Python -B -m unittest discover -s tests -v
$env:PYTHONPATH = (Resolve-Path 'waveform_generator/python').Path
& $Python -B -m unittest discover -s waveform_generator/tests/python -v

& $Python -I -B waveform_generator/tools/verify_processor.py `
  C:/Users/RyanGin/dds_native_repro_20261113 `
  --cc D:/AMDDesignTools/2025.2/tps/mingw/10.0.0/win64.o/nt/bin/gcc.exe `
  --vectors audit/vectors

& D:/DevelopTools/MATLAB/bin/matlab.exe -wait -batch "addpath('tests'); r=runtests({'tests/test_host_transport.m','tests/test_host_lifecycle.m'}); assertSuccess(r); addpath('app','app/source/matlab'); s=radarlab.selfcheck(fullfile(pwd,'app'),fullfile(tempdir,'dds_selfcheck_repro_20261113')); assert(s.offline_pass);" `
  -logfile C:/Users/RyanGin/dds_matlab_repro_20261113.log

& pwsh -NoProfile -File waveform_generator/tools/build_processor.ps1 `
  -Xsa C:/Users/RyanGin/dds_rebuild_20261113/waveform_generator_platform_probe_fresh.xsa `
  -Output C:/Users/RyanGin/dds_vitis_probe_20261113_02 `
  -Purpose PlatformProbe `
  -Vitis D:/AMDDesignTools/2025.2/Vitis/bin/vitis.bat
```

Check `$LASTEXITCODE` after every native command. These sample absolute paths
are the recorded host's paths, not required installation locations.
The native C and Vitis output directories must not already exist.
Compiler Python uses the standard library; no pip dependencies were needed.
MATLAB selfcheck warns, rather than failing waveform generation, if Signal
Processing Toolbox is unavailable. That toolbox is needed for the LFM
linearity/STFT analysis, which was not an acquired-data test here.

Vector exports were also exercised: `& $Python -I -B tests/export_host_vectors.py`
produced 24 schema3 frames; MATLAB `addpath('tests'); export_cwq2_vectors;`
produced 11 CWQ2 command frames. These overwrite `audit/vectors` with
deterministic test data; they do not exchange packets with a device.

## Actual Vitis probe and source snapshot

Input: the freshly regenerated, fixed **no-BIT** XSA documented in
[FPGA_REBUILD_VERIFICATION.md](FPGA_REBUILD_VERIFICATION.md).
Its SHA-256 is
`f63fa1842c8949df96a5f776d8c4af094b22942cd2ad4b80f481e52d750a5b14`.
The build result confirms an empty `xsa_bitstream_members` list.

The probe created the SDT platform, standalone A53 domain, lwIP 2.2.0 BSP,
FSBL, PMUFW and application. It verified:

- ELF64 little-endian AArch64 FSBL/application and ELF32 MicroBlaze PMUFW.
- `COMPACT_WAVEFORM_SYSTEM`, control aperture `0x80100000–0x8010FFFF`
  and RFDC aperture `0x80000000–0x8003FFFF`.
- 64 KiB EL3/EL1 stacks, linker map matching ELF symbols, and no application
  load segment overlapping the retained epoch page at `0x3FFF0000`.
- Unchanged C/H/LD source inventory, source hashes, compiled snapshot and XSA.

Artifacts in `C:/Users/RyanGin/dds_vitis_probe_20261113_02/artifacts`:

| Artifact | SHA-256 |
|---|---|
| `fsbl.elf` | `2622937742e718c73e69c8adcc00be8af50c6cc659d1561b0bdb71ecaa92091d` |
| `pmufw.elf` | `16ed344bda9722b76a3dabc17085d5ab6236085c8189b974fe04c2ea089ec51f` |
| `waveform_server.elf` | `17eb02a0acfe28ce002b7370b48868474e2e35577af0e8c42ce04b5274dc5f4f` |
| `waveform_server.map` | `8772f4c60d52f1ad2acddac507266d1f1b0ff334072775c02ebd39947bf7cda4` |
| `waveform_hardware.xsa` | `f63fa1842c8949df96a5f776d8c4af094b22942cd2ad4b80f481e52d750a5b14` |

Probe application ID is `0x2B4C0879`. **Do not use it as a deployed device
identity or change the GUI's historical binding to it.** It is neither paired
with a current implemented BIT nor validated on a board.

The long probe ran the copies frozen at launch. During it, review tightened
Git provenance to require tracked source anchors and added the PowerShell 7
requirement. The C/H/LD sources and XSA did not change. The final wrapper/helper
changes passed the offline tests, but the full Vitis build was not repeated
with those final script bytes. The fingerprint includes script hashes, so a
future build can have a different ID and ELF hash. No byte-identical final
script rebuild is claimed.

| Script | Probe snapshot SHA-256 | Final reviewed working-tree SHA-256 |
|---|---|---|
| `build_processor.py` | `e5f369ea56d2305a3b5f32cf6f94fbac9b0a948098bfd129676674a992287d3e` | `467e548846a802b512321006714a52970fabd2536b27bcf65f25770213acc90b` |
| `build_processor.ps1` | `3fc8e90fb68d4258898c8439ce877edaadd499bc67a3912f8921c9bdb651ee2b` | `1299a2d47d71ae6c5a9826adfb7dc260df5ce10e4d6556482a942b67cee97076` |

Hashes above describe bytes on this Windows worktree; checkout line-ending
conversion can change source-file hashes. The recorded Git HEAD was
`0f1eadf0bb668c2e60a02a129605924ab4c938c9`, with local build-script edits.
Exact inputs are the source/script hashes, not a claim that HEAD alone contains
the entire tested working tree.

## Failures, warnings and untested boundaries

The first attempt at `C:/Users/RyanGin/dds_vitis_probe_20261113` failed at the
version gate before creating a platform. AMD's installed Windows 2025.2
`vitis.bat` deliberately returns `exit /b 1` from its version-banner handler.
The wrapper now accepts version-query exit 0 or 1 only with a matching 2025.2
banner. A build still requires exit 0 and the success status for the requested
purpose. The successful second attempt used a new directory; failed output was
not reused or described as a successful build.

Logs are not warning-free. Retained warnings include an SDT fallback for
`CONFIG.PSU__PSS_REF_CLK__FREQMHZ`, vendor CMake Windows path-escape warnings,
xilsecure/xilmailbox requirements, BSP/lwIP warnings, serial LTO, and an existing
signedness comparison in `clock_chip_spi.c`. They were not suppressed or
treated as proof of board correctness. Actual reference clocks, PHY behavior,
MTS/SYSREF and board wiring still require hardware review and acceptance.

Not run: current full synthesis/implementation/STA, BIT generation,
include-BIT XSA, `MatchingCandidate` target build, BOOT.BIN packaging, boot,
programming, real TCP, RFDC synchronization, or analog RF measurements.
The scripts do not create BOOT.BIN. Linux toolchain builds and Linux GUI were
not run. Bash-wrapper control flow was tested on Windows Git Bash with tool
fixtures; this is not a Linux Vitis build.

## Evidence locations and hashes

Local evidence is outside the source tree; these paths are records, not files
shipped to a new clone. Re-run the commands to obtain new evidence.

| Local evidence | SHA-256 |
|---|---|
| `C:/Users/RyanGin/dds_vitis_probe_20261113_02/build_result.json` | `6d19a6fee80903428ae2e3acf23f596b7a9ff47528f0762e9914005171f38bf0` |
| `C:/Users/RyanGin/dds_vitis_probe_20261113_02/console.txt` | `0cd62fcb13c9ad94b52a5f65fcb6a7ec533ae4ae6276eca6c20d7e3032b4abc3` |
| `C:/Users/RyanGin/dds_vitis_probe_20261113_02/vitis_server_native.log` | `4da3a5debb72e33de02d6fd86d65d54142dc72cbbaef7f5e0d44b517ff6f9c72` |
| `C:/Users/RyanGin/dds_native_repro_20261113/verification.json` | `20bf96242824a14872b75d74b336f95aabd38b66472568da1b34d04065da82b9` |
| `C:/Users/RyanGin/dds_matlab_repro_20261113.log` | `8f10fa147878d77808a4932c66ff0a3d8c4285e6b1357504c178f0182867d1bb` |
| `C:/Users/RyanGin/dds_matlab_selfcheck_repro_20261113.log` | `b902ac79b8c668ae310a6a0bf50cf5b8887508a9322ad97565cd03fb9a5f0d87` |
| `C:/Users/RyanGin/dds_python_root_repro_20261113.log` | `e575d7f0afa4cd617f0212ef6dc7d735f57ebb4602faf5c01b8699b51a69cb3d` |
| `C:/Users/RyanGin/dds_python_compiler_repro_20261113.log` | `ef275805cd15ae9d9bc87a38207f2e25b619b0f3bd3548917e41eafbf511b9c0` |

Changes made: fixed nested-checkout/archive provenance; made Bash tool paths
overridable and enforced version/purpose gates; added the PowerShell 7 wrapper;
added 18 offline regressions, with failure-first checks for the reproduced
provenance/version/PowerShell issues. No source ABI, firmware algorithm,
deployment binding, README, Git commit, push, or release was changed by this
verification work. Test-generated manifest line-ending changes were restored;
pre-existing untracked logs were left untouched.
