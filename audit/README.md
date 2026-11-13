# MATLAB GUI and host protocol audit, 2026-11-13

Base: release branch `codex/release-20261110`, commit
`7a33d72897ca40339ebb9e049dd3447ba531d6d3`.
Work was performed in an independent local clone. No FPGA, scope, TCP endpoint,
VISA session, programming operation, or remote publication was used.

## Corrected defects

1. **CWQ2 uncertain outcome could be followed by START.** A CRC-valid response
   with the wrong message type or payload size was checked outside the uncertainty
   handler. The old driver threw an assertion but retained `unknown=false`.
   A deterministic gateway reproduced STOP receiving the wrong ACK followed by
   an actual START request. Validation now stays inside the uncertainty boundary.
   Status 27 (dirty/uncertain outcome) also locks mutation, consistently with the
   schema3 session driver. Read-only discovery and explicit STOP remain available.
2. **The Python integrity decoder accepted invalid plan metadata.** Recomputing
   the outer header CRC allowed bad header length, transport status, PLN1 magic,
   schema version, table CRC, LUT length, or LUT CRC to pass `unpack`. The decoder
   now validates these fields and the payload capacity. Valid packet serialization
   is unchanged. This strengthens the compiler's offline oracle; it is not a claim
   that the firmware previously accepted the same malformed input.

Regression evidence: `python_before.log`, `matlab_before.log` demonstrate the
pre-fix failures. The `*_after.log` / `matlab_extended.log` files record the
post-fix runs. MATLAB fixtures use injected function handles only.

Final results: Python 8/8 tests pass (including 12 waveform/width/Nyquist boundary
subcases and seven corrupted-header subcases); MATLAB 14/14 pass; post-patch real
selfcheck passes CW, LFM, NLFM, HOP and global RF NLFM. Code Analyzer scanned
97 files with style/maintenance diagnostics and no parser errors; no blanket
warning-free claim is made.

The initial nine MATLAB tests used gateway-level adapter receipts and Controller
preview, not a complete host transaction. The five subsequently added lifecycle
tests exercise the real Controller -> FpgaAdapter -> waveform_controller /
cw_hop_control -> byte exchange stack. Only service wait and transport are replaced.
The deterministic peer checks request CRCs and records packet hashes. It is not
the C server or RTL and is not evidence that those independent layers accept the
requests. No legacy mode=2 CW mock test is counted as current integration proof.

`matlab_lifecycle.log` records all 14 MATLAB tests passing. The five
`host_lifecycle_*.json` traces record:

1. Main Controller connect/preview/preload/start/stop, with exactly STOP, NYQUIST,
   ordinary LOAD, START, STOP mutations and correct Controller state gates.
2. Ordinary -> CWQ2 -> ordinary. CW preload must perform CW STOP, ordinary STOP,
   NYQUIST, neutral ordinary LOAD, CW BEGIN/POINT/CODE/SEAL. Neutral header mode
   and compensation are zero, only channel 0 is enabled, and amplitude is zero.
   No APPLY or START is permitted until the explicit user-flow START. Leaving
   CWQ2 must STOP that route before ordinary LOAD.
3. An executed START with malformed ACK makes the Controller UNKNOWN, blocks a
   second START without issuing a frame, and still permits explicit STOP.
4. A malformed neutral LOAD ACK prevents CW BEGIN and START. Explicit CW STOP
   remains usable despite retired adapter connection evidence.
5. A malformed STOP ACK leaves UNKNOWN; a separately requested STOP can recover.
   This is explicit retry of the safe stop action, not automatic replay.

## ABI and deployment identity

- Current GUI selects LAB compact schema3: ABI ID `0x56313038`, ABI version
  `0x00030003`, capabilities including `0x300`, capacities at least 128 segments
  per profile / 256 total. Historical advanced schema3 instead requires ABI
  `0x00030001` and capacities 512 / 4096; these are not interchangeable.
- DPD1 is little endian. Plan header 256 bytes; profile/slot/segment records
  104/64/88 bytes with record CRCs. DAC sample/word rates are 6.4 GHz / 400 MHz.
  Disabled channel descriptors remain present; both disabled is rejected.
- Mutations require explicit, nonzero uint32 `fpga.expected_build_id` before any
  device side effect. Normal HELLO verifies the PS-reported identity. It does
  **not** prove that PL and PS are paired, timing closes, or RF is correct.
- `app/config/firmware_capabilities.json` names historical build `0x187D9B3C`
  and historical `MATCHING_VITIS_2025_2_BUILD_PASS`. It is a release contract,
  not evidence of a new integration build. The release guide explicitly says
  selfcheck does not hash or inspect local PS/PL artifacts. Preserve this
  provenance; bind a future deployment only to its real build result.
- CWQ2 message `0x1B` contains 34 uint32 words: CWQ2 magic, epoch, 32 command
  words. ACK type is `0x9B`, payload 256 bytes. LOAD includes a safe neutral
  ordinary plan before BEGIN/POINT/CODE/SEAL. The vector sequence is not a
  substitute for this operational precondition.

## Module review and verification checklist

`source_inventory.json` lists all 102 in-scope source files with SHA-256.
`matlab_code_analyzer.json` contains per-file results for all 97 MATLAB files.
The five Python modules parse successfully. There are no byte-identical files
within this release's in-scope source tree. This does not prove absence of
semantic duplication or unreachable code.

| Modules | Review / evidence | Remaining boundary |
|---|---|---|
| +radarlab/compile, compileRF, settings, capabilities, deviceConfig | Read mapping/identity gates; real CW/LFM/NLFM/HOP offline selfcheck and 6.5–11.5 GHz global NLFM compile | No analog mapping calibration or RF measurement |
| waveform_compiler/{compiler,compact_plan,quadratic_sweep,protocol} | Read all modules; unit cases cover three waveform kinds, minimum/maximum widths, Nyquist zones, fine/tail timing, global seam, disabled channels, CRC and metadata rejection | Not an exhaustive numerical proof of all polynomial or compensation inputs |
| +waveform/{frame,response,control,bootHello,run,status,commandReceipt,exchange,requireBuildIdentity}, waveform_controller | Read transport/session flow and build gate; frame CRC and pre-transport build rejection tests | Real TCP fragmentation/timeouts and FPGA terminal ACK behavior untested |
| cw_hop_{control,plan,neutral,connection}, +radarlab/hopForecast | Read command generation, uncertainty handling and xorshift forecast; actual HOP offline compile; malformed response/dirty response regression tests | Real trigger/PS/PL behavior requires integrated validation |
| FpgaAdapter, Hardware, Controller | Read ownership, generation cancellation, state gates; gateway regressions plus five real-host byte-transport lifecycle tests through Controller | Full graphical click flows, concurrent callback cancellation and device errors not exhaustively exercised |
| ScopeAdapter, +waveform/scope*, readIeeeBlock | Read transport ownership and shared binary block boundary; LF/CRLF and transfer-bound regression | Actual instrument SCPI behavior untested |
| ConfigStore, InstrumentConfig, AtomicFile, Paths | Read validation, path relocation, atomic writes; exercised by compiler/controller/selfcheck | Power-loss durability is explicitly outside atomic file guarantee |
| +correction_image, +dac_math, +lfm_correction, +link_correction | Code Analyzer plus call-chain review; retained as nonredundant quality/image helpers | H-model compensated calibration not fully exercised in this audit |
| integrity, analyze, lfmToolkit, lfmTrack, alignNLFM, capture/plot helpers | Code Analyzer; focused review of evidence/coverage gating | No acquired-data RF/measurement acceptance |
| open, +ui, defaults, upgradeConfig and other frontend helpers | Code Analyzer, constructor/configuration call-chain checks | No claim of full GUI visual or interaction acceptance |

The original root `main_linear.m` / `NLFM_R2.m` are research/analysis entry points,
not the recommended GUI. They were not deleted merely because they are not on
the current GUI path. Repeated compilation in `waveform_controller` and
`waveform.run` is a possible performance improvement, not removed during a safety
and interoperability patch. Shared IEEE block decoding and correction helpers
are already centralized; do not replace those with independent copies.

Comparison with the imported main-branch MATLAB tree is separately recorded in
`matlab_legacy_comparison.json` and `matlab_legacy_differences.diff`: 91 old files,
30 identical after newline-only normalization, 12 changed, 49 old-only. Do not
delete the five duplicate `+correction_image/private` helpers in isolation:
old-only unpack/validation functions bind private helpers to their own folder.
Likewise, the old `waveform_config_tools` supports save/load/export/status APIs
absent from the release's model-only version. These are compatibility differences,
not redundant implementations that can be blindly replaced. Current entry points
must prefer the release path; the old CW driver uses an unsupported BEGIN mode.

## Reproduce

From the repository root, using the shipped Python 3.12.15:

```
app/runtime/python/python.exe -I -B tests/test_host_protocol.py -v
app/runtime/python/python.exe -I -B tests/export_host_vectors.py
```

In MATLAB (tested R2026b, executable `D:/DevelopTools/MATLAB/bin/matlab.exe`):

```
addpath('tests');
export_cwq2_vectors;
r = runtests({'tests/test_host_transport.m','tests/test_host_lifecycle.m'});
assertSuccess(r);
audit_host_sources;
addpath('app','app/source/matlab');
s = radarlab.selfcheck(fullfile(pwd,'app'),fullfile(pwd,'audit','data'));
assert(s.offline_pass);
```

`vectors/schema3_manifest.json` records three valid and 21 malformed CRC-repaired
frames with parameters, expected classification and SHA-256.
`vectors/cwq2_manifest.json` records 11 real host command frames. These are suitable
for independent C parser tests. Invalid vectors intentionally preserve the outer
CRC so a parser must validate the inner contract, rather than reject by chance.

## Action log and honest acceptance boundary

1. Read global/project instructions and ub-mode; cloned the clean release locally.
2. DevSpace failed with Internal error; continued with local tools, without
   retrying a denied remote route or changing the original checkout.
3. Read release deployment docs and protocol/compiler/adapter call chains.
4. Ran the real offline selfcheck before changes; it passed all five compiles.
5. Added negative tests, observed failures, then applied two small source fixes.
6. Ran Python/MATLAB regression, per-file source analysis and exported vectors.
7. Kept logs and source inventory; prepared a local commit for integration.
8. Added five Controller-to-byte-transport lifecycle scenarios on request; all
   fourteen MATLAB tests passed together. No production logic changes were needed.

Offline pass is not hardware/RF acceptance. Final integration still needs matched
PS/PL artifacts and build identity, firmware parser/RTL tests, Vivado/Vitis
implementation checks, and explicitly authorized on-device and RF measurements.
