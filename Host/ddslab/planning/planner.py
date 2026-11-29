"""Convert editable experiment settings to an immutable wire packet and previews."""

from math import ceil, isfinite

import numpy as np
from waveform_compiler.compiler import compile_config

from .config import hop_forecast, integer, load_capabilities, mround, upgrade
from .quality import FS, compile_quality, load_model


def channel(
    kind, start, stop, width, delay=0, gain=1, phase=0, enabled=True, advance=0, trim=0
):
    if type(enabled) is not bool or not all(
        isfinite(v) for v in (start, stop, width, delay, gain, phase, advance, trim)
    ):
        raise ValueError("Invalid DAC channel settings")
    return dict(
        kind=kind,
        shape="quadratic",
        enabled=enabled,
        start_MHz=start,
        stop_MHz=stop,
        width_us=width,
        delay_us=delay,
        amplitude=gain,
        phase_deg=phase,
        advance_ps=advance,
        phase_trim_deg=trim,
    )


def rf_channels(c, cfg, cap):
    kind = c["mode"]
    a, z = c["f0_hz"], c["f1_hz"] if kind != "CW" else c["f0_hz"]
    lo = cap["rf_lo_hz"]
    split = cap["rf_split_hz"]
    w = c["pulse_s"] * 1e6
    g, p = c["amplitude"], c["phase_deg"]
    if not cap["rf_band_hz"][0] <= min(a, z) <= max(a, z) <= cap["rf_band_hz"][1]:
        raise ValueError("RF endpoints outside supported range")
    if kind == "NLFM" and not 1 <= w <= 500:
        raise ValueError("RF NLFM width must be 1..500 us")
    cross = min(a, z) < split < max(a, z)
    base = cap["rf_dac_band_hz"][0] / 1e6
    rows = [
        channel(kind, base, base, min(w, 1), gain=g, phase=p, enabled=False)
        for _ in range(2)
    ]
    cfg["mode"] = (
        "NLFM_DEMO"  # RF panel starts from the nlfm preset for all basic modes.
    )
    if kind == "NLFM":
        rows = [
            channel(kind, 450, 2950, w, gain=g, phase=p, enabled=False)
            for _ in range(2)
        ]
    if cross and kind == "NLFM":
        if z <= a or p != 0:
            raise ValueError(
                "Cross-band NLFM requires an ascending, zero-initial-phase sweep"
            )
        cfg["nlfm"].update(
            global_duration_us=w,
            rf_mapping=dict(lo_hz=lo, start_hz=a, stop_hz=z, seam_hz=split),
        )
        rows = [
            channel(kind, (a - lo[0]) / 1e6, (split - lo[0]) / 1e6, w, gain=g),
            channel(kind, (split - lo[1]) / 1e6, (z - lo[1]) / 1e6, w, gain=g),
        ]
    elif cross:
        n = mround(c["pulse_s"] * FS)
        cut = ceil(n * (split - a) / (z - a)) / FS
        i = int(a > split)
        rows[i] = channel(
            kind, (a - lo[i]) / 1e6, (split - lo[i]) / 1e6, cut * 1e6, gain=g, phase=p
        )
        rows[1 - i] = channel(
            kind,
            (split - lo[1 - i]) / 1e6,
            (z - lo[1 - i]) / 1e6,
            (c["pulse_s"] - cut) * 1e6,
            cut * 1e6,
            g,
            p,
        )
    else:
        i = int(min(a, z) >= split)
        rows[i] = channel(
            kind, (a - lo[i]) / 1e6, (z - lo[i]) / 1e6, w, gain=g, phase=p
        )
    return rows


def advanced_channels(c, cfg, root, cap):
    rows = c["compensation_channels"]
    channels = [
        channel(r[0], r[1], r[2], r[3], r[4], r[5], r[6], r[10], r[7], r[8])
        for r in rows
    ]
    cfg["ch"], cfg["dac"]["nyquist"] = channels, [r[9] for r in rows]
    active = [r for r in channels if r["enabled"]]
    if not active:
        raise ValueError("Enable at least one DAC")
    if c["compensation_enabled"] or c["quality_file"]:
        q = load_model(root, c["quality_file"])
        mapping = q["mapping"]
        cfg["panel_metadata"].update(
            model_sha256=q["model_sha256"], model_file=q["model_file"]
        )
    else:
        q = None
        mapping = dict(
            schema="LFM-FINAL-MAP-1",
            phase_reference="dac_frame",
            sample_rate_hz=FS,
            word_rate_hz=400e6,
            reference_plane="declared combined DAC plane",
            link_id="declared-user-stitch",
            ch=[
                dict(
                    logical_channel=i,
                    physical_port=f"declared DAC{i}",
                    nyquist_zone=r[9],
                    rf_offset_hz=0,
                    frequency_sign=1,
                    phase_sign=1,
                    phase_offset_rad=0,
                )
                for i, r in enumerate(rows)
            ],
        )
    if not (q or c["stitch_enabled"]):
        return None, None
    if any(r["kind"] != "LFM" for r in channels) or cfg["dac"]["nyquist"] != [
        m["nyquist_zone"] for m in mapping["ch"]
    ]:
        raise ValueError(
            "Common-target correction requires two LFM channels and matching Nyquist zones"
        )
    first = min(r["delay_us"] for r in active)
    last = max(r["delay_us"] + r["width_us"] for r in active)
    if last <= first:
        raise ValueError("Common target has no duration")
    target = dict(
        kind="LFM",
        start_hz=c["stitch_start_mhz"] * 1e6,
        stop_hz=c["stitch_stop_mhz"] * 1e6,
        duration_s=(last - first) * 1e-6,
        origin_s=first * 1e-6,
        phase0_rad=0,
        reference_plane=mapping["reference_plane"],
    )
    chassis = min(target["start_hz"], target["stop_hz"]) >= cap["rf_band_hz"][0]
    if chassis and (
        max(target["start_hz"], target["stop_hz"]) > cap["rf_band_hz"][1]
        or not q
        or any(
            abs(m["rf_offset_hz"] - lo) >= 1 or m["frequency_sign"] != 1
            for m, lo in zip(mapping["ch"], cap["rf_lo_hz"])
        )
    ):
        raise ValueError(
            "Chassis RF requires the declared dual-LO upper-sideband mapping"
        )
    for i, (ch, m) in enumerate(zip(channels, mapping["ch"])):
        if not ch["enabled"]:
            continue
        for key, t in (
            ("start_MHz", ch["delay_us"]),
            ("stop_MHz", ch["delay_us"] + ch["width_us"]),
        ):
            frac = (t - first) / (last - first)
            rf = target["start_hz"] + (target["stop_hz"] - target["start_hz"]) * frac
            ch[key] = (rf - m["rf_offset_hz"]) / m["frequency_sign"] / 1e6
        if chassis:
            n = mround(ch["width_us"] * 6400)
            a = ch["start_MHz"] * 1e6
            z = (ch["stop_MHz"] - (ch["stop_MHz"] - ch["start_MHz"]) / n) * 1e6
            if (
                min(a, z) < cap["rf_dac_band_hz"][0] - 1
                or max(a, z) > cap["rf_dac_band_hz"][1] + 1
            ):
                raise ValueError("Channel window outside usable DAC band")
            if c["compensation_enabled"]:
                lower, upper = q["models"][i]["metadata"]["valid_band_hz"]
                requested = [
                    min(a, z) + m["rf_offset_hz"],
                    max(a, z) + m["rf_offset_hz"],
                ]
                held = [max(0, lower - requested[0]), max(0, requested[1] - upper)]
                cfg["panel_metadata"].setdefault("h_coverage", []).append(
                    dict(
                        channel=i,
                        requested_rf_hz=requested,
                        measured_band_hz=[lower, upper],
                        held_edge_width_hz=held,
                    )
                )
                if c["h_boundary_policy"] == "strict" and any(held):
                    raise ValueError("Requested RF band outside calibration coverage")
    if c["stitch_enabled"]:
        cfg["stitch"] = dict(enabled=True, mapping=mapping, target=target)
    if q:
        q["target"] = target
        slope = q.get("calibration", {}).get("chirp_slope_hz_per_s")
        if c["compensation_enabled"] and slope is not None:
            requested = (target["stop_hz"] - target["start_hz"]) / target["duration_s"]
            if not isfinite(slope):
                raise ValueError("Invalid calibration slope")
            cfg["panel_metadata"].update(
                calibration_slope_hz_per_s=slope,
                requested_slope_hz_per_s=requested,
                cross_slope=abs(requested - slope) > max(1, abs(slope) * 1e-9),
            )
    return q, target


def cw_preview(parameters):
    """Encode the CWQ2 BEGIN and per-point descriptors without a transport."""
    rf = list(parameters["rf_GHz"])
    n = integer(len(rf), 1, 256)
    if len(set(rf)) != n or any(not 6.5 <= f <= 11.5 for f in rf):
        raise ValueError("Expected distinct in-band RF points")
    amplitude = parameters.get("amplitude", 1)
    gains = parameters.get("point_gain", [1] * n)
    phases = parameters.get("phase_deg", [0] * n)
    if not 0 <= amplitude <= 1 or len(gains) != n or len(phases) != n:
        raise ValueError("Invalid point gains or phases")
    mode = parameters.get("hop_mode", "sequence")
    seed = integer(parameters.get("random_seed", 1), 1, 2**32 - 1)
    codes = (
        [integer(k, 1, n) for k in parameters.get("codes", [])]
        if mode == "sequence"
        else []
    )
    hop_forecast(mode, seed, codes, count=0, point_count=n)
    commands = []
    for i, (f, g, p) in enumerate(zip(rf, gains, phases)):
        if not 0 <= g <= 1 or not isfinite(p):
            raise ValueError("Invalid gain or phase")
        path = int(f >= 9)
        step = mround((f - (6.05 + 2.5 * path)) / 6.4 * 2**60)
        phi = mround((p % 360) / 360 * 2**60) % 2**60
        commands.append(
            [
                33,
                i,
                path,
                step & 0xFFFFFFFF,
                step >> 32,
                phi & 0xFFFFFFFF,
                phi >> 32,
                mround(amplitude * g * 65535),
            ]
        )
    return dict(
        begin_command=[32, len(codes), n, int(mode == "random"), seed],
        point_commands=commands,
        codes=codes,
    )


def compile_hop(c, cfg, cap):
    table = list(c["hop_table_hz"])
    n = integer(len(table), 1, cap["hop_max_points"])
    if len(set(table)) != n or any(
        not cap["rf_band_hz"][0] <= f <= cap["rf_band_hz"][1] for f in table
    ):
        raise ValueError("Expected distinct RF frequency points in range")
    seed = integer(c["seed"], 1, cap["max_seed"])
    if c.get("hop_generated_seed") != seed or c.get("hop_generated_range_hz") != [
        c["hop_min_hz"],
        c["hop_max_hz"],
    ]:
        raise ValueError("Hop seed or range changed. Regenerate the preview.")
    if (c["hop_custom_table"] and table != c["hop_custom_hz"]) or (
        not c["hop_custom_table"] and n != c["hop_point_count"]
    ):
        raise ValueError("Hop table changed. Regenerate the preview.")
    codes = c["codes"] if c["hop_mode"] == "sequence" else []
    if (
        c["hop_custom_table"]
        and c["hop_mode"] == "sequence"
        and max(codes, default=0) != n
    ):
        raise ValueError("Highest sequence index must match custom table length")
    expected = hop_forecast(c["hop_mode"], seed, codes, point_count=n)
    if list(c["frequencies_hz"]) != [table[i - 1] for i in expected]:
        raise ValueError("Hop sequence changed. Regenerate the preview.")
    cfg["cw_sequence"] = dict(
        rf_GHz=[f / 1e9 for f in table],
        codes=codes,
        hop_mode=c["hop_mode"],
        amplitude=c["amplitude"],
        random_seed=seed,
        phase_deg=[c["phase_deg"]] * n,
        point_gain=[1] * n,
    )
    preview = cw_preview(cfg["cw_sequence"])
    begin, commands = preview["begin_command"], preview["point_commands"]
    frequencies = [(cmd[3] + (cmd[4] << 32)) * FS / 2**60 for cmd in commands]
    packet = np.asarray(
        begin + [v for row in commands for v in row] + [int(i) - 1 for i in codes],
        dtype="<u4",
    ).tobytes()
    # Build the idle clearing plan independently of any preceding experiment.
    neutral = dict(
        schema=3,
        lab={"enabled": True},
        dac={"nyquist": [1, 1]},
        compensation=False,
        pri_us=10,
        mode="LFM_QUALITY",
        ch=[channel("CW", 1000, 1000, 1, gain=0, enabled=i == 0) for i in range(2)],
    )
    neutral_packet, neutral_report = compile_config(neutral)
    report = dict(
        begin_command=begin,
        point_commands=commands,
        codes=[int(i) for i in codes],
        neutral_report=neutral_report,
        neutral_packet=neutral_packet,
        neutral_zones=[1, 1],
    )
    quant = np.array(
        [frequencies[i - 1] + cap["rf_lo_hz"][commands[i - 1][2]] for i in expected]
    )
    dac = np.array([frequencies[i - 1] for i in expected])
    analysis = dict(
        c,
        frequencies_hz=(
            quant if c.get("scope_reference_plane") == "chassis_rf" else dac
        ).tolist(),
    )
    analysis.update(
        f0_hz=min(analysis["frequencies_hz"]),
        f1_hz=max(analysis["frequencies_hz"]),
        measurement_reference_verified=True,
    )
    table_rows = [
        dict(
            Index=k,
            TargetRF_Hz=table[i - 1],
            ActualRF_Hz=r,
            DAC_Channel=commands[i - 1][2],
            ActualDAC_Hz=d,
            Dwell_s=None,
            Cumulative_s=None,
        )
        for k, (i, r, d) in enumerate(zip(expected, quant, dac), 1)
    ]
    return dict(
        mode="HOP",
        config=c,
        cfg=cfg,
        packet=packet,
        neutral_packet=neutral_packet,
        report=report,
        hop_table=table_rows,
        source="OFFLINE_COMPILED",
        packet_is_transport_frame=False,
        reference_time_s=np.arange(256),
        quantized_frequency_hz=quant,
        reference_frequency_hz=quant,
        actual_dac_frequency_hz=dac,
        hop_frequency_plane="RF",
        analysis_config=analysis,
        analysis_config_base=c,
        preview_time_s=[],
        preview_voltage_v=[],
        summary=f"{n} 个候选频点，前 256 次外触发的预测。",
    )


def digital_preview(report, row, n, quality=None):
    freq = np.full(len(n), np.nan)
    phase = np.zeros(len(n))
    gain = np.zeros(len(n))
    for seg in row["segments"]:
        local = n - seg["start_word"] * 16
        valid = (
            (local >= 0)
            & (local < seg["length_words"] * 16)
            & (n < row["sample_count"])
        )
        a = local[valid].astype(float)
        p = np.asarray(seg["phase"], float) / 2**60
        amp = np.asarray(seg["amplitude"], float) / 2**60
        terms = np.array(
            [np.ones(len(a)), a, a * (a - 1) / 2, a * (a - 1) * (a - 2) / 6]
        )
        phase[valid] = p @ terms
        gain[valid] = amp @ terms
        freq[valid] = (p[1] + a * p[2] + a * (a - 1) / 2 * p[3]) * FS
    if quality is not None:
        inside = np.isfinite(freq)
        q = quality["lut_entries"][n[inside] // (16 * quality["lut_hold_cycles"])]
        phase[inside] += (q & 65535) / 65536
        gain[inside] *= (q >> 16) / 65536
    return freq, gain * np.cos(2 * np.pi * phase)


def compile_plan(config, root):
    c = upgrade(config)
    cap = load_capabilities(root)
    kind = c["mode"]
    if kind not in ("CW", "LFM", "NLFM", "HOP") or c["h_boundary_policy"] not in (
        "strict",
        "hold",
    ):
        raise ValueError("Unknown waveform mode or H boundary policy")
    if not (
        0 <= c["amplitude"] <= 1
        and isfinite(c["phase_deg"])
        and isfinite(c["pri_s"])
        and c["pri_s"] > 0
        and (kind == "HOP" or c["pri_s"] <= cap["pri_max_s"])
        and isfinite(c["pulse_s"])
        and c["pulse_s"] > 0
    ):
        raise ValueError("Invalid gain, phase, pulse duration or PRI")
    if kind == "NLFM" and c["nlfm_model"] != "quadratic":
        raise ValueError("Firmware supports quadratic NLFM only")
    advanced = kind == "LFM" and any(
        c[k] for k in ("compensation_enabled", "stitch_enabled", "lfm_custom_channels")
    )
    rf = c["frequency_input"] == "RF" and not advanced
    a, z = c["f0_hz"], c["f1_hz"] if kind != "CW" else c["f0_hz"]
    cfg = dict(
        schema=3,
        mode="NLFM_DEMO" if kind == "NLFM" else "LFM_QUALITY",
        lab=dict(enabled=True),
        dac=dict(nyquist=[1, 1]),
        pri_us=c["pri_s"] * 1e6,
        nlfm=dict(shape="quadratic"),
        compensation=False,
        panel_metadata={},
        fpga=dict(
            host=c.get("fpga_host"),
            port=c.get("fpga_port", 5001),
            expected_build_id=cap["expected_build_id32"],
        ),
    )
    if kind == "HOP":
        return compile_hop(c, cfg, cap)
    if not advanced and (kind != "CW" and a == z or c["pri_s"] < c["pulse_s"]):
        raise ValueError("Sweep endpoints must differ and the pulse must fit the PRI")
    image, quality, target = None, None, None
    if advanced:
        for key in ("compensation_enabled", "stitch_enabled", "lfm_custom_channels"):
            if type(c[key]) is not bool:
                raise ValueError(f"{key} must be boolean")
        model, target = advanced_channels(c, cfg, root, cap)
        if c["compensation_enabled"]:
            cfg.update(compensation=True, mapping=model["mapping"])
            image, quality = compile_quality(
                cfg, model, target, c["h_boundary_policy"], c["comp_amp_policy"]
            )
        if model:
            cfg["quality"] = dict(mapping=model["mapping"], target=target)
    elif rf:
        cfg["ch"] = rf_channels(c, cfg, cap)
    else:
        if not cap["dac_band_hz"][0] <= min(a, z) <= max(a, z) <= cap["dac_band_hz"][1]:
            raise ValueError("DAC endpoints outside selected band")
        cfg["ch"] = [
            channel(
                kind,
                a / 1e6,
                z / 1e6,
                c["pulse_s"] * 1e6,
                gain=c["amplitude"],
                phase=c["phase_deg"],
                enabled=(i == 0),
            )
            for i in range(2)
        ]
    packet, report = compile_config(cfg, image)
    if report["sample_rate_hz"] != cap["sample_rate_hz"]:
        raise ValueError("Compiler/firmware sample rate mismatch")
    if quality:
        report["quality"] = quality
    return make_preview(c, cap, cfg, packet, report, rf, advanced, target)


def make_preview(c, cap, cfg, packet, report, rf, advanced, target):
    active = [row for row in report["profiles"] if row["enabled"]]
    row = active[0]
    ci = row["channel"]
    ch = cfg["ch"][ci]
    fs = report["sample_rate_hz"]
    count = mround(c["pulse_s"] * fs) if rf else row["sample_count"]
    n = np.unique(
        np.floor(np.linspace(0, count - 1, min(4096, count)) + 0.5).astype(int)
    )
    t = n / fs
    duration = count / fs
    lo = cap["rf_lo_hz"]
    a, z = (
        (c["f0_hz"], c["f1_hz"])
        if rf
        else (ch["start_MHz"] * 1e6, ch["stop_MHz"] * 1e6)
    )
    if c["mode"] == "CW":
        z = a
    reference = a + (z - a) * (t / duration) ** (2 if c["mode"] == "NLFM" else 1)
    roles = [
        dict(
            channel=r["channel"],
            enabled=r["enabled"],
            lo_hz=lo[r["channel"]],
            start_s=r["start_sample"] / fs,
            duration_s=r["sample_count"] / fs,
            dac_start_hz=k["start_MHz"] * 1e6,
            dac_stop_hz=k["stop_MHz"] * 1e6,
        )
        for r, k in zip(report["profiles"], cfg["ch"])
    ]
    if rf:
        quant = np.full(len(t), np.nan)
        for r in active:
            f, _ = digital_preview(report, r, n - r["start_sample"])
            known = np.isfinite(f)
            quant[known] = f[known] + lo[r["channel"]]
        if not np.all(np.isfinite(quant)):
            raise ValueError("Compiled RF target contains a gap")
    else:
        quant, _ = digital_preview(report, row, n)
    nt = np.arange(min(8192, row["sample_count"]))
    lut = report["quality"]["channels"][ci] if cfg["compensation"] else None
    _, wave = digital_preview(report, row, nt, lut)
    if not advanced and not rf:
        time = nt / fs
        phase = c["phase_deg"] / 360 + a * time
        if c["mode"] == "LFM":
            phase += (z - a) * time**2 / (2 * c["pulse_s"])
        elif c["mode"] == "NLFM":
            phase += (z - a) * time**3 / (3 * c["pulse_s"] ** 2)
        wave = c["amplitude"] * np.cos(2 * np.pi * phase)
    analysis = dict(
        c,
        f0_hz=a,
        f1_hz=z,
        pulse_s=duration,
        pulse_start_s=row["start_sample"] / fs if not rf else 0,
        reference_time_s=t,
        reference_frequency_hz=reference,
        measurement_reference_verified=True,
    )
    base_analysis = dict(analysis)
    plane = c.get("scope_reference_plane", "direct_dac")
    if rf and plane == "direct_dac":
        if len(active) != 1:
            analysis.update(
                measurement_reference_verified=False,
                measurement_reference_note="直连 DAC 需要唯一启用通道",
            )
        else:
            analysis.update(
                f0_hz=ch["start_MHz"] * 1e6,
                f1_hz=ch["stop_MHz"] * 1e6,
                reference_frequency_hz=quant - lo[ci],
            )
    if advanced and plane == "chassis_rf":
        mapping = cfg.get("quality", cfg.get("stitch", {})).get("mapping", {})
        if target and all(
            abs(m["rf_offset_hz"] - l) < 1
            and m["nyquist_zone"] == m["frequency_sign"] == 1
            for m, l in zip(mapping["ch"], lo)
        ):
            duration = target["duration_s"]
            t = np.linspace(0, duration, 4096)
            reference = (
                target["start_hz"]
                + (target["stop_hz"] - target["start_hz"]) * t / duration
            )
            n = np.floor((t + target["origin_s"]) * fs + 0.5).astype(int)
            quant = np.full(len(t), np.nan)
            windows = []
            for r in active:
                f, _ = digital_preview(report, r, n - r["start_sample"])
                valid = np.isfinite(f)
                quant[valid] = f[valid] + lo[r["channel"]]
                k = cfg["ch"][r["channel"]]
                windows.append(
                    [k["delay_us"] * 1e-6, (k["delay_us"] + k["width_us"]) * 1e-6]
                )
            windows.sort()
            if len(windows) > 1 and windows[1][0] <= windows[0][1]:
                windows = [[windows[0][0], max(w[1] for w in windows)]]
            analysis.update(
                f0_hz=target["start_hz"],
                f1_hz=target["stop_hz"],
                pulse_s=duration,
                pulse_start_s=target["origin_s"],
                reference_time_s=t,
                reference_frequency_hz=reference,
                lfm_analysis_windows_s=windows,
            )
        else:
            analysis.update(
                measurement_reference_verified=False,
                measurement_reference_note="当前模型未绑定双上边带机箱",
            )
    elif not rf and not advanced and plane == "chassis_rf":
        a += lo[0]
        z += lo[0]
        analysis.update(
            f0_hz=a,
            f1_hz=z,
            reference_frequency_hz=reference + lo[0],
            measurement_reference_verified=(
                cap["rf_band_hz"][0] <= min(a, z) <= max(a, z) <= cap["rf_split_hz"]
            ),
        )
    summary = f"{c['mode']} · {count} DAC 样本 · {len(packet)} 字节"
    if cfg["compensation"]:
        summary += f" · H 补偿（{c['h_boundary_policy']}，{c['comp_amp_policy']}）"
        coverage = cfg["panel_metadata"].get("h_coverage", [])
        if any(any(h["held_edge_width_hz"]) for h in coverage):
            summary += " · H 边缘延伸区未经标定"
    return dict(
        mode=c["mode"],
        config=c,
        analysis_config_base=base_analysis,
        settings=dict(quality_file=cfg["panel_metadata"].get("model_file", "")),
        compensation_model_sha256=cfg["panel_metadata"].get("model_sha256"),
        cfg=cfg,
        packet=packet,
        report=report,
        summary=summary,
        source="OFFLINE_COMPILED",
        packet_is_transport_frame=True,
        rf_target=rf,
        rf_channels=roles,
        analysis_config=analysis,
        reference_time_s=t,
        reference_frequency_hz=reference,
        quantized_frequency_hz=quant,
        preview_time_s=nt / fs,
        preview_voltage_v=wave,
        preview_dac_channel=ci,
        preview_amplitude_unit="normalized digital amplitude",
        actual_pulse_s=count / fs,
        actual_start_hz=quant[0],
        actual_end_hz=quant[-1],
        compensation_enabled=cfg["compensation"],
        stitch_enabled=bool(cfg.get("stitch")),
        quantization=dict(
            sample_count=count,
            sample_interval_s=1 / fs,
            initial_phase_deg=(row["segments"][0]["phase"][0] / 2**60 * 360) % 360,
            digital_amplitude=row["segments"][0]["amplitude"][0] / 2**60,
            first_phase_coefficients_q60=row["segments"][0]["phase"],
            first_amplitude_coefficients_q60=row["segments"][0]["amplitude"],
        ),
    )
