> Historical record: this describes the pre-separation checkout and its original paths; it is not a test of the reorganized tree.

# Desktop rebuild, 2026-11-14

## Scope and provenance

The source baseline was `6e48c0393fd363377097b572546efc8f70fad845` on
`main`. The subsequent branch changes contain audit documentation only; they
do not change the RTL, constraints, processor source or build scripts used in
this build. Vivado 2025.2 SW build 6299465 / IP build 6300035 and Vitis
2025.2 were used with `xczu47dr-ffve1156-2-e`. The waveform clock constraint
remained 400 MHz. No board was connected, programmed, or started.

The first build used a long desktop path. Synthesis of the AXI protocol
converter failed while writing its checkpoint with `[Common 17-680]` because a
generated path was 262 characters. A fresh build in a shorter desktop directory
recreated the project and completed without that error. The failed run was not
used as evidence for the successful build.

## FPGA results

The repository `build_vivado.tcl` regenerated the BD/IP, reopened the project,
completed synthesis and routing, and generated the independent reports and
checkpoint. It exited 0 with `WAVEFORM_GENERATOR_ROUTED`; all 249,981 routable
nets were fully routed and route status reported zero routing errors. The
script checked the 2.5 ns waveform clock, absence of black boxes, and severe
DRC. The routed DRC report had 37 warnings and no errors.

| Check | Result |
|---|---|
| Setup | **FAIL:** WNS −0.254 ns, TNS −379.568 ns, 4,598 failing endpoints |
| Hold | PASS: WHS +0.002 ns, THS 0, no failing endpoints |
| Pulse width | PASS: worst slack +0.250 ns, no failing endpoints |
| Bus skew | PASS: four constraints, worst slack +2.075 ns |

The repository's numeric timing gate exited 3 with `ROUTED_TIMING_FAIL`, as
expected for negative setup slack. This BIT is a locally generated candidate,
not a timing-closed or hardware-accepted firmware release. The CDC report
includes 18 critical findings (CDC-10: 2, CDC-11: 12, CDC-13: 4), plus warnings;
their disposition is **NOT_RUN**. The methodology report has 15 findings,
including unknown CDC logic and two missing I/O delay warnings. CDC,
methodology, I/O coverage, MTS/SYSREF and physical RF acceptance remain open.

Vivado `write_bitstream` and `write_hw_platform -fixed -include_bit` completed
with exit 0. The XSA's embedded BIT SHA-256 matched the generated BIT's
SHA-256. The products remain in the local build directory.

| Product | SHA-256 |
|---|---|
| `waveform_generator_top.bit` | `ed6e0d70ce6085e7f71037ab9e1c01c1585cddaa5f90280e01eee3ba0239b643` |
| `waveform_hardware.xsa` | `15b8f59f31ef325a5ddfec9efbbf20a0cd29b3baf988ac242a1632f6ba7c9a35` |

## Vitis result

`build_processor.ps1 -Purpose MatchingCandidate` used that XSA and returned 0
with `MATCHING_VITIS_2025_2_BUILD_PASS`. The source and copied-source inventory
checks passed, and the generated XSA copy matched the input hash. The build
record reports matching ELF/map stack symbols, two 64 KiB stacks, and a clear
reserved epoch page. The resulting application build ID is `0x88FF40F6`;
this does not alter the GUI's historical expected device identity.
The GUI still expects `0x187D9B3C` for the previously configured device; its
HELLO identity check will reject the new application's `0x88FF40F6` until a
future, explicitly authorized deployment and identity binding are validated.

| Product | SHA-256 |
|---|---|
| `waveform_server.elf` | `e11be56c1b55cf26c8186e4102dfbe0265e59d5272486ba3bca55e05eb734348` |
| `fsbl.elf` | `39d9385817532fcea76a7143ddd701f7a0311efc665a8cb56fb6f4128bd5e684` |
| `pmufw.elf` | `4c0cebc105eb44f2ac844684acd8059021f9fdc67babaf72aefd65990622f727` |

No BOOT.BIN, hardware programming, real Ethernet, MTS/SYSREF or analog RF
test was performed. See `DESKTOP_HOST_COMPARISON_20261114.md` for the release
comparison and offline host, C and RTL test results.
