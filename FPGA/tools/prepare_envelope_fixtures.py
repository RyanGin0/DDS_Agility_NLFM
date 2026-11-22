#!/usr/bin/env python3
"""Production-compiler fixtures for per-channel RF envelope output testing."""
import json
from pathlib import Path
import struct
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT/"python"))
from waveform_compiler import compiler, protocol as wire


def prepare(out):
    out.mkdir(parents=True, exist_ok=False)
    cases = [
        ("CW", "NLFM_DEMO", [".64", ".48"], "1.28", ["0", ".16"], [".7", ".5"], [True, True]),
        ("LFM", "NLFM_DEMO", ["1.28", "1.28"], "1.28", ["0", "0"], [".7", ".5"], [True, True]),
        ("NLFM", "NLFM_DEMO", [".64015625", ".48"], "2", [".04015625", ".2"], ["0", "0"], [True, True]),
        ("LFM", "LFM_QUALITY", [".64", ".48"], "2", [".32", "0"], [".7", ".5"], [True, True]),
        ("CW", "NLFM_DEMO", [".48", ".64"], "1.28", [".16", "0"], [".7", ".5"], [False, True]),
        ("CW", "NLFM_DEMO", [".32015625", ".64"], "1.28", [".04015625", "0"], [".7", ".5"], [True, False]),
    ]
    manifest = []
    for i, (kind, mode, width, pri, delays, gains, enabled) in enumerate(cases):
        ch = [dict(kind=kind, shape="quadratic", start_MHz=250 + c * 300,
                   stop_MHz=250 + c * 300 + (0 if kind == "CW" else 200),
                   width_us=width[c], delay_us=delays[c], amplitude=gains[c],
                   enabled=enabled[c],
                   phase_deg=0, advance_ps=0, phase_trim_deg=0) for c in range(2)]
        cfg = dict(schema=3, lab=dict(enabled=True), mode=mode, compensation=False,
                   pri_us=pri, dac=dict(nyquist=[1, 1]), ch=ch)
        packet, report = compiler.compile_config(cfg)
        decoded = wire.unpack(packet)
        def mem(name, values, digits):
            (out / f"case{i}_{name}.mem").write_text("".join(f"{v:0{digits}x}\n" for v in values))
        u32 = lambda b, offset: struct.unpack_from("<I", b, offset)[0]
        mem("profiles", [int.from_bytes(p, "little") for p in decoded["profiles"]], 208)
        mem("slots", [int.from_bytes(p, "little") for p in decoded["slots"]], 128)
        mem("segments", [int.from_bytes(p, "little") for p in decoded["segments"]], 176)
        period = u32(decoded["slots"][0], 4)
        earliest = min((c for c in range(2) if report['profiles'][c]['enabled']),
                       key=lambda c: report["profiles"][c]["start_sample"])
        mem("counts", [2, 1, u32(packet, 172), u32(packet, 204), len(decoded["segments"]),
                       period, earliest, i], 8)
        mem('geometry', [v for row in report['profiles']
                         for v in (row['start_sample'], row['sample_count'], int(row['enabled']))], 8)
        (out / f"case{i}_config.json").write_text(json.dumps(cfg, indent=2) + "\n")
        manifest.append(dict(case=i, kind=kind, mode=mode, period_words=period,
                             earliest_channel=earliest, zero_amplitude=not any(float(x) for x in gains)))
    (out / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print("ENVELOPE_FIXTURES_PASS", len(cases))


if __name__ == "__main__":
    prepare(Path(sys.argv[1]).resolve())
