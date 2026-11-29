"""Editable waveform parameters and the selected host/firmware contract."""

from copy import deepcopy
import json
from math import ceil, floor, isfinite
from pathlib import Path
import re

import numpy as np


def project_path(root, key, default):
    root = Path(root)
    manifest = root / "paths.json"
    paths = (
        json.loads(manifest.read_text(encoding="utf-8-sig")).get("paths", {})
        if manifest.exists()
        else {}
    )
    return root / paths.get(key, default)


def load_capabilities(root):
    cap = json.loads(
        project_path(
            root, "capabilities_file", "app/config/firmware_capabilities.json"
        ).read_text(encoding="utf-8-sig")
    )
    if (cap["schema_version"], cap["capability_version"], cap["profile"]) != (
        1,
        1,
        "LAB2_schema3_CWQ2",
    ):
        raise ValueError("Unsupported firmware capabilities schema")
    versions = cap.get("firmware_versions", {"legacy": cap})
    selected = cap.get("selected_firmware", "legacy")
    if selected not in versions:
        raise ValueError("selected_firmware must name a firmware_versions entry")
    builds = []
    for version in versions.values():
        identity = version["expected_build_id"]
        if not re.fullmatch(r"0x[0-9A-Fa-f]{8}", identity) or not int(identity, 16):
            raise ValueError("Invalid expected_build_id")
        builds.append("0x" + identity[2:].upper())
    cap.update(
        versions[selected],
        selected_firmware=selected,
        compatible_build_ids=sorted(set(builds)),
    )
    cap["expected_build_id32"] = int(cap["expected_build_id"], 16)
    for key in (
        "sample_rate_hz",
        "timing_clock_hz",
        "pri_max_s",
        "pulse_min_s",
        "pulse_max_s",
        "nlfm_cross_min_s",
    ):
        if not isfinite(cap[key]) or cap[key] <= 0:
            raise ValueError(f"Invalid {key}")
    for key in ("dac_band_hz", "rf_band_hz", "rf_dac_band_hz", "rf_lo_hz"):
        lo, hi = cap[key]
        if not 0 <= lo < hi or not isfinite(hi):
            raise ValueError(f"Invalid {key}")
    if not (
        cap["pulse_min_s"]
        <= cap["nlfm_cross_min_s"]
        <= cap["pulse_max_s"]
        <= cap["pri_max_s"]
        and cap["rf_band_hz"][0] < cap["rf_split_hz"] < cap["rf_band_hz"][1]
        and cap["dac_band_hz"][1] <= cap["sample_rate_hz"] / 2
    ):
        raise ValueError("Inconsistent firmware limits")
    integer(cap["hop_preview_count"], 256, 256)
    integer(cap["hop_max_points"], 1, 256)
    integer(cap["max_seed"], 1, 2**32 - 1)
    cap["timing_tick_s"] = 1 / cap["timing_clock_hz"]
    return cap


def integer(v, lo, hi):
    if (
        isinstance(v, (bool, str))
        or not isfinite(v)
        or int(v) != v
        or not lo <= v <= hi
    ):
        raise ValueError(f"Expected integer in [{lo}, {hi}], got {v!r}")
    return int(v)


def mround(x):
    return floor(x + 0.5) if x >= 0 else ceil(x - 0.5)


def upgrade(config):
    result = dict(
        format_version=1,
        mode="LFM",
        frequency_input="DAC",
        f0_hz=100e6,
        f1_hz=300e6,
        pulse_s=50e-6,
        pri_s=200e-6,
        amplitude=0.2,
        phase_deg=0,
        pulse_start_s=0.0,
        nlfm_model="quadratic",
        seed=20261024,
        hop_min_hz=6.6e9,
        hop_max_hz=8.9e9,
        hop_point_count=256,
        hop_mode="sequence",
        hop_custom_table=False,
        hop_custom_hz=[],
        codes=[],
        hop_run_mode="external_trigger_cyclic",
        lfm_custom_channels=False,
        compensation_enabled=False,
        stitch_enabled=False,
        quality_file="",
        comp_rf_duration_s=500e-6,
        comp_rf_auto=False,
        comp_amp_policy="raw_fullscale",
        stitch_start_mhz=100,
        stitch_stop_mhz=500,
        h_boundary_policy="hold",
        compensation_channels=[
            ["LFM", 100, 300, 50, 0, 0.2, 0, 0, 0, 1, True],
            ["LFM", 300, 500, 50, 40, 0.2, 0, 0, 0, 1, True],
        ],
    )
    result.update(deepcopy(config))
    if result["format_version"] != 1 or result["frequency_input"] not in ("DAC", "RF"):
        raise ValueError("Unsupported experiment format or frequency_input")
    rows = result["compensation_channels"]
    if len(rows) == 22:
        rows = [rows[::2], rows[1::2]]
    if len(rows) != 2 or any(
        not isinstance(row, (list, tuple)) or len(row) != 11 for row in rows
    ):
        raise ValueError("compensation_channels must have two rows of 11 fields")
    result["compensation_channels"] = [list(row) for row in rows]
    if result["comp_amp_policy"] == "smooth5_fullscale":
        result["comp_amp_policy"] = "raw_fullscale"
    return result


def hop_forecast(mode, seed, codes, count=256, point_count=256):
    n = integer(point_count, 1, 256)
    if mode == "sequence":
        codes = [integer(i, 1, n) for i in codes]
        if not 1 <= len(codes) <= 256:
            raise ValueError("Sequence requires 1..256 indices")
        return [codes[i % len(codes)] for i in range(count)]
    if mode != "random" or n < 2:
        raise ValueError("Random mode requires at least two points")
    state = integer(seed, 1, 2**32 - 1)
    result = []
    previous = -1
    for _ in range(count):
        limit = n - (previous >= 0)
        mask = (1 << (limit - 1).bit_length()) - 1
        while True:
            state ^= (state << 13) & 0xFFFFFFFF
            state ^= state >> 17
            state ^= (state << 5) & 0xFFFFFFFF
            index = (state >> 24) & mask
            if index < limit:
                break
        previous = index + int(0 <= previous <= index)
        result.append(previous + 1)
    return result


def regenerate_hop(config):
    c = upgrade(config)
    seed = integer(c["seed"], 1, 2**32 - 1)
    if c["hop_custom_table"]:
        table = list(c["hop_custom_hz"])
    else:
        n = integer(c["hop_point_count"], 1, 256)
        a, b = c["hop_min_hz"], c["hop_max_hz"]
        if not 6.5e9 <= a <= b <= 11.5e9:
            raise ValueError("Hop RF range must be within 6.5..11.5 GHz")
        # Preserve the operation order of MATLAB linspace before Q60 conversion.
        table = [b] if n == 1 else [a + i * (b - a) / (n - 1) for i in range(n)]
        c["codes"] = (
            np.argsort(np.random.RandomState(seed).random_sample(n)) + 1
        ).tolist()
    if (
        not 1 <= len(table) <= 256
        or len(set(table)) != len(table)
        or not all(6.5e9 <= f <= 11.5e9 for f in table)
    ):
        raise ValueError("Expected 1..256 distinct in-band RF frequencies")
    if (
        c["hop_custom_table"]
        and c["hop_mode"] == "sequence"
        and max(c["codes"], default=0) != len(table)
    ):
        raise ValueError("Highest sequence index must match custom table length")
    indices = hop_forecast(c["hop_mode"], seed, c["codes"], point_count=len(table))
    c.update(
        hop_table_hz=table,
        hop_preview_codes=indices,
        frequencies_hz=[table[i - 1] for i in indices],
        hop_generated_mode=c["hop_mode"],
        hop_generated_codes=c["codes"][:],
        hop_generated_seed=seed,
        hop_generated_range_hz=[c["hop_min_hz"], c["hop_max_hz"]],
    )
    return c


def defaults(root):
    cap = load_capabilities(root)
    return regenerate_hop(
        dict(
            protocol=cap["protocol"],
            expected_build_id=cap["expected_build_id"],
            fpga_host="192.168.1.10",
            fpga_port=5001,
            scope_host="192.168.1.100",
            scope_signal_channel=1,
            scope_reference_plane="direct_dac",
        )
    )


def map_comp_rf(config):
    c = upgrade(config)
    a, b = c["stitch_start_mhz"] * 1e6, c["stitch_stop_mhz"] * 1e6
    t = c["comp_rf_duration_s"]
    if not (6.5e9 <= min(a, b) < max(a, b) <= 11.5e9 and 0 < t <= 0.001):
        raise ValueError("Invalid LFM RF range or total duration")
    split = 9e9
    if min(a, b) < split < max(a, b):
        count = mround(t * 6.4e9)
        cut = ceil(count * (split - a) / (b - a)) / 6.4e9
        t = count / 6.4e9
        intervals = [(a, split, cut, 0, True), (split, b, t - cut, cut, True)]
        if a > b:
            intervals.reverse()
    else:
        i = int(min(a, b) >= split)
        intervals = [
            (6.5e9, 6.5e9, min(t, 1e-6), 0, False),
            (9e9, 9e9, min(t, 1e-6), 0, False),
        ]
        intervals[i] = a, b, t, 0, True
    for i, (start, stop, width, delay, enabled) in enumerate(intervals):
        if width > 0.0005:
            raise ValueError("Single DAC pulse exceeds 500 us")
        lo = (6.05e9, 8.55e9)[i]
        row = c["compensation_channels"][i]
        row[:5] = [
            "LFM",
            start / 1e6 - lo / 1e6,
            stop / 1e6 - lo / 1e6,
            width * 1e6,
            delay * 1e6,
        ]
        row[9:] = [1, enabled]
    c.update(
        lfm_custom_channels=True,
        stitch_enabled=False,
        comp_rf_auto=True,
        pri_s=max(t, c["pri_s"]),
    )
    return c


def sync_lfm(config, origin):
    c = upgrade(config)
    if c["mode"] != "LFM":
        return c
    if origin == "basic":
        if c["frequency_input"] == "RF":
            c.update(
                stitch_start_mhz=c["f0_hz"] / 1e6,
                stitch_stop_mhz=c["f1_hz"] / 1e6,
                comp_rf_auto=True,
            )
        c["comp_rf_duration_s"] = c["pulse_s"]
    elif origin == "comp":
        a, b = c["stitch_start_mhz"], c["stitch_stop_mhz"]
        c.update(
            f0_hz=a * 1e6,
            f1_hz=b * 1e6,
            frequency_input="RF" if min(a, b) >= 6500 else "DAC",
            pulse_s=c["comp_rf_duration_s"],
        )
    else:
        raise ValueError("Unknown LFM synchronization origin")
    return c


def preview_config(config):
    c = upgrade(config)
    if c["mode"] == "HOP":
        return regenerate_hop(c)
    if c["mode"] == "LFM":
        if (
            (c["lfm_custom_channels"] or c["compensation_enabled"])
            and c["comp_rf_auto"]
            and not c["stitch_enabled"]
        ):
            c = map_comp_rf(c)
        if c["lfm_custom_channels"] or c["compensation_enabled"] or c["stitch_enabled"]:
            c = sync_lfm(c, "comp")
    return c
