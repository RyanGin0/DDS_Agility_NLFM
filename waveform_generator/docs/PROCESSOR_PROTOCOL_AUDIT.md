# Processor and host protocol audit

Date: 2026-11-13. Source baseline: main `ebec94797a1c4e1efd1630122e2173a194d3f1f3`; FPGA provenance branch `1a7deb73a61d2bafa87904156fc58c35004f6344` carries the same processor source.

## Result and verification boundary

Two production TCP defects were reproduced and fixed. All 45 final native test invocations passed on Windows with the AMD 2025.2 installation's MinGW GCC 9.5.0, using `-std=c11 -Wall -Wextra -Werror -O2`. These are production C executions with mock lwIP and MMIO, **not a board test or a production ELF build**.

No JTAG, physical network connection to the FPGA, programming, oscilloscope, clock-chip write, or RF output operation was performed. This report does not claim hardware timing closure, analog correctness, or that every historical code path has been exercised.

Final local evidence: `audit/processor_acceptance/verification.json` and adjacent logs. Failed-before-fix evidence: `audit/processor_red/`. These directories contain generated executables and fixtures and should not be committed as source.

## Confirmed defects and fixes

### Fatal TCP write could corrupt memory

`flush_transmit()` aborts the client on a non-`ERR_MEM` write error. That resets `pending_rx_bytes` while `consume_bytes()` is still on the stack. `process_pending_stream()` previously subtracted the consumed count from that reset zero, then attempted an enormous `memmove`.

- Before fix: both receive-time and queued-frame/sent-callback failure tests exited with Windows access violation `-1073741819`.
- Fix: stop processing immediately if consuming the frame aborted the client.
- Related contract defect: receive, sent and poll callbacks returned `ERR_OK` after aborting their PCB. They now return `ERR_ABRT` when their client PCB has been aborted, as required by lwIP.
- Four regression scenarios pass: receive, sent with a queued coalesced request, sent while flushing a large response, and poll retry. Each verifies reconnection and zero leaked PCB/pbuf objects.

### Rejected STOP incorrectly relinquished CW ownership

`complete_frame()` cleared `cw_api_active` before the runtime validated a PLAN_STOP's boot epoch or operation. A wrong-epoch STOP was correctly NACKed but still resumed LAB polling and admitted subsequent LAB requests while CW still owned the hardware.

- Before fix: the regression expecting the subsequent LAB STATUS to remain blocked failed because it received a status ACK.
- Fix: relinquish CW ownership only after a **new** STOP operation is accepted, either completed or genuinely pending. Rejected STOP and historical operation replays do not change ownership.
- Regressions: a valid CW BEGIN, invalid-epoch PLAN_STOP, then LAB STATUS preserves the mode exclusion. A completed ordinary STOP followed by CW BEGIN and replay of the old STOP also retains CW ownership. A genuinely new STOP transfers ownership and permits LAB STATUS again. Existing CW direct STOP and compact-plan timeout/STOP tests remain passing.

## Tests actually executed

| Test | Result and scope |
| --- | --- |
| `hop_protocol` | CW envelope, header CRC and payload CRC pass. |
| `hop_mailbox` | Actual HAL command packing, snapshot decode, capability mismatch, range errors, timeout and uncertain command write without resend pass. |
| `hop_tcp` | Actual TCP dispatch with mock HAL: magic, epoch, fragmented BEGIN, random-mode parameters, QUERY, CRC, cleared stale ARM ownership and rejected STOP ownership pass. |
| `waveform_tcp` | 51,596 callback checks plus 216 HAL checks; compact HELLO, rejected legacy/retired mode, plan load/apply, lost ACK/reconnect without republish, CRC, timeout and STOP pass. Removed legacy MMIO accesses remain zero. |
| `boot_epoch` | Six checks: absent identity, wrong build, CRC error, failed consume, success and replay rejection. |
| `tcp_stream` | 926,089 checks; 100 maximum 524,288-byte payload transfers/reconnections, 1,000 seeded malformed-header cases, one-byte fragmentation, pbuf chains, coalescing, backpressure, time wrap, partial disconnect, server restart and BSP close-pending handling. Final PCB/pbuf counts zero. This legacy test intentionally returns VALIDATED, not hardware APPLIED. |
| `tcp_lifecycle` | Four separately executed fatal-write cases, all pass after failing before the fix. |
| Host schema3 vectors | 24 host-generated vectors, each hash checked: CW/LFM/NLFM valid frames accepted; 21 deliberately malformed variants rejected with no BEGIN/PUBLISH. Valid original frames are PLAN_VALIDATE. A separate test changes only action to LOAD_APPLY and repairs the header CRC, then runs the same host payload through production TCP/runtime/HAL against the mailbox model. |
| Host CWQ2 vectors | 11 hash-checked real host frames pass production envelope validation: QUERY, BEGIN, four POINT, four CODE, SEAL. QUERY correctly permits epoch zero. This is **envelope interoperability**, not execution of an entire physical CW programming session. |

The test runner previously compiled four suites only; several useful existing mock suites were included as helpers but their main routines were not executed. The complete stream suite and the boot epoch cases now have explicit executable entry points. `--cc` and `CC` select an existing compiler, output paths are absolute, Windows executables get `.exe`, and compiler-local DLLs are available to child processes. An optional `--vectors` path enables host interoperability checks.

The independent review also questioned cleanup after `tcp_close()` allocation failure. The installed AMD 2025.2 `lwip220_v1_3/src/lwip-2.2.0/src/core/tcp.c` was inspected directly: `tcp_close_shutdown_fin()` converts `ERR_MEM` to `TF_CLOSEPEND` plus `ERR_OK`; the TCP timer owns eventual disposal. `tcp_send_fin()`/`tcp_enqueue_flags()` return only OK/MEM on this valid-PCB path, and LISTEN is freed directly. The existing deferred-close test matches this implementation. A generic claim of an `ERR_MEM` PCB leak was therefore not accepted as a defect. The mock comment was updated to identify the installed version.

Reproduction from repository root, with a fresh output directory:

```powershell
app/runtime/python/python.exe waveform_generator/tools/verify_processor.py waveform_generator/audit/processor_rerun --cc 'D:\AMDDesignTools\2025.2\Vitis\tps\mingw\10.0.0\win64.o\nt\bin\gcc.exe' --vectors HOST_VECTOR_DIRECTORY
```

Use `--vectors audit/vectors` from the integrated repository root. That directory contains `schema3_manifest.json`, `cwq2_manifest.json`, and their binary frames. Omit `--vectors` for the self-contained native suites.

## Wire and mailbox consistency

- Wire magic `0x31445044`, protocol major 1, accepted minor 0/1, little-endian fields; common/update/plan headers 32/128/256 bytes. Maximum ordinary/plan payloads 524,288/586,368 bytes. Both header and payload lengths are checked before decode. CRC-32/ISO-HDLC uses polynomial `0xEDB88320`; header CRC zeroes bytes 24..27.
- Compact RTL, C and host agree on ABI ID `0x56313038`, ABI version `0x00030003`, CW capability `0x43575132`, per-profile segment limit 128 and total segment limit 256. HELLO's `0x100` and `0x200` capability bits are conditional on the actual HAL identity. An unknown version does not advertise compact support.
- Historical advanced schema3 `0x00030001`, limits 512/4096, is deliberately distinct. Wire parsing compatibility is not permission to drive a mismatched hardware image. Compact runtime rejects the retired grouped mode and ARM/SWITCH/DISARM path.
- Mailbox offsets agree with `waveform_axi_registers.sv`: ID 0x000, version 0x004, busy 0x008, result 0x00C, command 0x010, CW capability 0x014, 32 argument words at 0x100, 64 response words at 0x200. Generated XSA headers determine the physical base. The adapter requires at least a 0x300-byte aperture.
- `waveform_device.c` uses device-memory mapping plus ordering barriers, consumes the retained boot identity before exposing it, and disables the legacy transaction owner when binding the asynchronous waveform HAL. The compact build never maps the removed correction-controller/LUT apertures.
- The ordinary waveform manager uses operation IDs, bounded history, SHA-256 content/action identity, boot epochs and generation binding. Replaying a completed load/start must not republish. CWQ2 has a separate state model and must not be assumed to offer the same replay semantics. A timeout or lost CW ACK requires QUERY/recovery, not blind resubmission.
- Source default `DPD_TCP_BUILD_ID=0x20261001` is an offline fallback. Production `build_processor.py` passes a computed candidate build ID. GUI historical binding `0x187D9B3C` is not the identity of a new build and must not be treated as one.

## Module disposition

| Source group | Purpose and audit coverage |
| --- | --- |
| `waveform_protocol` | Boundary validation, table geometry/CRC and selectors; native plus real host vectors. |
| `waveform_tcp_server` | Single-client lwIP transport, buffering, errors and dispatch; stress and new fatal-write/ownership regressions. |
| `waveform_runtime` | Plan identity, lifecycle, async completion and replay; compact TCP/HAL integration. Historical retired-mode tests are not presented as current product features. |
| `waveform_hw_access` / `waveform_mailbox_registers` | Ordered command mailbox, snapshot, load/seal/publish/stop; mock MMIO checks and source-to-RTL register comparison. |
| `boot_epoch` | One-time retained boot identity; explicit six-check suite. |
| `waveform_device` | A53 BSP adapter, cache/barriers, generated addresses and build identity; source reviewed, needs matching XSA/BSP target build. |
| `correction_controller` / `correction_transaction` / `correction_device_adapter` | Legacy compatibility and diagnostic support. Compiled for mock integration, not the compact production MMIO owner. Their entire historical functionality was not requalified here. |
| `correction_ram_selftest` | Legacy direct-LUT diagnostic library; no call from the present compact startup path. Retained as historical support, not advertised as active compact functionality. It must not be invoked against the removed apertures. |
| `ethernet_interface` | GEM3, DP83867, interrupts, lwIP timer and interface initialization; source reviewed, hardware bring-up not executed. Mock transport tests do not validate the PHY. |
| `clock_chip_spi` / `clock_chip_status` / `processor_platform` / `waveform_server_main` | Board GPIO/SPI/clock, RFDC and main-loop startup support; source reviewed, actual board initialization and analog configuration not executed. |

No published wire identifier or hardware ABI was renamed, and no unsupported historical module was silently deleted. Remaining board-specific code needs a fresh matching Vitis build and the separate authorized hardware acceptance phase. Native passing results are necessary but are not sufficient to claim all layers are error-free on hardware.

## Change log

1. Read repository constraints and existing tests before changes; located the installed native GCC without installing software.
2. Reproduced the two TCP failures with tests before touching their production logic.
3. Applied bounded fixes to buffer lifetime/callback returns and CW ownership only.
4. Made the existing verification runner usable on Windows, enabled the complete stream/boot suites, and added real host-vector verification.
5. Executed all 45 final invocations and kept hardware access disabled throughout.
