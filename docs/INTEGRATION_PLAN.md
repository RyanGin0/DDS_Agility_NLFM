# Integrated signal-generator review plan

## Goal and boundaries

Combine the three observed GitHub branch tips into one source-level stage on main, preserving their histories and the original user's working directories. Keep Vivado/Vitis 2025.2, xczu47dr-ffve1156-2-e, 400 MHz waveform clock, 6.4 GS/s, 16 samples/word and the current compact ABI. No hardware connection, flashing, or RF acceptance is part of this offline review.

## Source decisions

- `main` ebec94797a1c4e1efd1630122e2173a194d3f1f3 supplies FPGA, processor, and their existing tests.
- `codex/fpga-bit-32201aac-20261113` 1a7deb73a61d2bafa87904156fc58c35004f6344 adds hardware provenance, not changed RTL.
- `codex/release-20261110` 7a33d72897ca40339ebb9e049dd3447ba531d6d3 supplies the current MATLAB GUI, host transport and bundled Python. Its history is unrelated to main; merge by reviewed content with all source parents retained, not by overwriting main.
- Keep the established architecture and fix reproduced defects. Replacing the generator architecture would invalidate existing waveform and latency evidence without addressing the integration request.
- Use `open_lab.m` as the recommended interface. Use `app/source/python/waveform_compiler` as the only compiler implementation, with a compatibility import path for existing FPGA regression tools. Keep genuinely different legacy MATLAB analysis and validation APIs isolated, rather than merging same-named functions blindly.

## Work and acceptance

1. Inventory every source module and all three branch tips. Preserve uncommitted local work.
2. Review all FPGA RTL modules individually: reset/CDC, AXI handshake, bounds, triggering, fanout, correction RAM and waveform engine. Reproduce defects before changing them, then run targeted and integration simulations with the AMD DDS/XPM models.
3. Review and test native processor parsing, stream fragmentation, error callbacks, ownership, epoch and MMIO contracts. Feed actual host-generated valid and invalid frames to the C parser.
4. Review the current MATLAB/Python source set, validate offline compilation, unknown transaction outcomes and ordinary/CW mode changes. Never equate mock transport with physical network or RF validation.
5. Run regressions against the integrated files, verify the canonical compiler emits the same packets through both entrypoints, and obtain a separate final review.
6. Record exact passed, failed and unrun gates, source identities and remaining hardware work. Commit and merge only the reviewed source stage, without manufacturing a new bit/ELF identity or changing historical deployment manifests.

## Principal risks

- A malformed but CRC-correct frame must not be accepted merely because its envelope is valid.
- A TCP abort must terminate processing immediately and obey lwIP callback ownership rules.
- An uncertain STOP/START reply must prevent replaying mutations until state is reconciled.
- A wrong epoch or replayed command must not transfer current waveform ownership.
- A single-module simulation is not complete RFDC integration, routed timing closure or analog acceptance. The historical -0.031 ns setup slack remains an open gate until reimplementation proves otherwise.
