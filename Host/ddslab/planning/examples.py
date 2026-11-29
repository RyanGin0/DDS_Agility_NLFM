"""Editable standalone controller presets using the schema-3 compiler API."""

from copy import deepcopy

from waveform_compiler.compiler import compile_config

from .planner import channel
from .quality import compile_quality


def preset(name):
    """Create a two-channel controller preset. The quality case requires measured models."""
    names = {
        "nlfm",
        "nlfm500",
        "stitch",
        "lfm",
        "quality",
        "cw",
        "mixed",
        "reverse",
        "timing",
        "amplitude",
        "slow",
        "zero",
    }
    name = name.lower()
    if name not in names:
        raise ValueError(
            f"Unknown preset {name!r}. Available: {', '.join(sorted(names))}"
        )
    demo = name in ("nlfm", "nlfm500")
    kind = "NLFM" if demo else "LFM"
    p = [channel(kind, 100, 900, 20, delay=delay, gain=0.7) for delay in (0, 20)]
    cfg = dict(
        schema=3,
        mode="NLFM_DEMO" if demo else "LFM_QUALITY",
        lab={"enabled": True},
        dac={"nyquist": [1, 1]},
        ch=p,
        nlfm={"shape": "quadratic"},
        pri_us=40,
        compensation=name == "quality",
    )
    if name in ("nlfm500", "nlfm", "lfm", "quality", "stitch"):
        cfg["pri_us"] = 1000
        p[0]["width_us"] = p[1]["width_us"] = 500
        p[1]["delay_us"] = 400 if name == "stitch" else 500
    if name == "nlfm500":
        cfg["dac"]["nyquist"] = [1, 2]
        p[1].update(start_MHz=5600, stop_MHz=4800)
    elif name == "stitch":
        p[0]["stop_MHz"] = 100 + 800 * 500 / 900
        p[1]["start_MHz"] = 100 + 800 * 400 / 900
        mapping = dict(
            schema="LFM-FINAL-MAP-1",
            phase_reference="dac_frame",
            sample_rate_hz=6.4e9,
            word_rate_hz=4e8,
            reference_plane="declared combined DAC plane",
            link_id="declared-user-stitch",
            ch=[
                dict(
                    logical_channel=i,
                    physical_port=f"declared DAC{i}",
                    nyquist_zone=1,
                    rf_offset_hz=0,
                    frequency_sign=1,
                    phase_sign=1,
                    phase_offset_rad=0,
                )
                for i in range(2)
            ],
        )
        target = dict(
            kind="LFM",
            start_hz=100e6,
            stop_hz=900e6,
            duration_s=900e-6,
            origin_s=0,
            phase0_rad=0,
            reference_plane=mapping["reference_plane"],
        )
        cfg["stitch"] = dict(enabled=True, mapping=mapping, target=target)
    elif name in ("cw", "zero", "mixed"):
        for i, ch in enumerate(p):
            if name == "mixed" and i == 0:
                continue
            ch.update(kind="CW", start_MHz=500 + 200 * i, stop_MHz=500 + 200 * i)
            if name == "zero":
                ch["amplitude"] = 0
    elif name == "reverse":
        for ch in p:
            ch["start_MHz"], ch["stop_MHz"] = ch["stop_MHz"], ch["start_MHz"]
    elif name == "timing":
        p[0]["width_us"] = p[1]["width_us"] = 10
        p[1]["delay_us"] = 25
    elif name == "amplitude":
        p[0]["amplitude"], p[1]["amplitude"] = 0.25, 0.5
    elif name == "slow":
        cfg["pri_us"] = 80
    return cfg


def compile_wire(config):
    """Compile an editable schema-3 preset, optionally with its measured quality models."""
    cfg = deepcopy(config)
    if cfg.get("schema") != 3:
        raise ValueError("Schema 3 required")
    image, quality_report = None, None
    if cfg.get("compensation", cfg["mode"] == "LFM_QUALITY"):
        q = cfg.get("quality")
        if (
            not q
            or not {"mapping", "models", "target", "options"} <= q.keys()
            or cfg["mode"] != "LFM_QUALITY"
        ):
            raise ValueError(
                "Compensation needs measured models, mapping, target and options"
            )
        cfg["mapping"] = q["mapping"]
        image, quality_report = compile_quality(
            cfg, q, q["target"], None, q["options"].get("amplitude_policy", "legacy")
        )
    packet, report = compile_config(cfg, image)
    if quality_report:
        report["quality"] = quality_report
    return packet, report
