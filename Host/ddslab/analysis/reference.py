"""Bind analysis frequencies to the captured signal's physical measurement plane."""

import numpy as np


def measurement_config(cfg, bundle=None, capabilities=None):
    if not bundle:
        return dict(
            cfg,
            measurement_reference_verified=False,
            measurement_reference_note="示波器已有记录，尚未确认对应当前 FPGA 配置",
        )
    if capabilities is None:
        from pathlib import Path
        from ..planning import load_capabilities

        capabilities = load_capabilities(Path(__file__).resolve().parents[2])
    base = bundle.get("analysis_config_base", bundle.get("analysis_config", cfg))
    q = dict(base)
    q.update({k: v for k, v in cfg.items() if k.startswith("scope_")})
    plane = cfg.get("scope_reference_plane", "direct_dac")
    q.update(
        scope_reference_plane=plane,
        measurement_reference_verified=True,
        measurement_reference_note="direct DAC",
    )
    if plane not in ("chassis_rf", "direct_dac"):
        return dict(
            q,
            measurement_reference_verified=False,
            measurement_reference_note="测量位置未知",
        )
    if bundle.get("rf_target"):
        if plane == "chassis_rf":
            return dict(q, measurement_reference_note="使用编译后的双 LO 机箱 RF 参考")
        q.update(
            measurement_reference_verified=False,
            measurement_reference_note="直连 DAC 需要唯一启用的通道和编译频率参考",
        )
        profiles = bundle.get("rf_channels", [])
        active = [p for p in profiles if p.get("enabled")]
        if len(profiles) != 2 or len(active) != 1:
            return q
        p = active[0]
        required = {
            "channel",
            "lo_hz",
            "start_s",
            "duration_s",
            "dac_start_hz",
            "dac_stop_hz",
        }
        if not required <= p.keys() or p["duration_s"] <= 0:
            return q
        freq = np.asarray(bundle.get("quantized_frequency_hz", [])) - p["lo_hz"]
        time = np.asarray(bundle.get("reference_time_s", [])) - p["start_s"]
        if (
            len(time) < 2
            or freq.shape != time.shape
            or np.any(np.diff(time) <= 0)
            or not (np.isfinite(time).all() and np.isfinite(freq).all())
        ):
            return q
        return dict(
            q,
            f0_hz=p["dac_start_hz"],
            f1_hz=p["dac_stop_hz"],
            pulse_start_s=p["start_s"],
            pulse_s=p["duration_s"],
            reference_time_s=time,
            reference_frequency_hz=freq,
            measurement_reference_verified=True,
            measurement_reference_note=f"直连 DAC 逻辑通道 {p['channel']}",
        )
    lo = np.asarray(capabilities["rf_lo_hz"])
    if cfg["mode"] == "HOP":
        f = np.asarray(bundle["quantized_frequency_hz"])
        if plane == "chassis_rf" and "hop_frequency_plane" not in bundle:
            f = (
                f
                + lo[
                    (
                        np.asarray(cfg["frequencies_hz"]) >= capabilities["rf_split_hz"]
                    ).astype(int)
                ]
            )
        if plane == "direct_dac":
            f = np.asarray(bundle.get("actual_dac_frequency_hz", f))
        return dict(q, frequencies_hz=f, f0_hz=f.min(), f1_hz=f.max())
    q.update(
        reference_frequency_hz=np.asarray(
            base.get("reference_frequency_hz", bundle["reference_frequency_hz"])
        ),
        reference_time_s=np.asarray(
            base.get("reference_time_s", bundle["reference_time_s"])
        ),
    )
    if plane == "direct_dac":
        return q
    w = bundle["cfg"]
    if (
        cfg.get("compensation_enabled")
        or cfg.get("stitch_enabled")
        or cfg.get("lfm_custom_channels")
    ):
        quality = w.get("quality", w.get("stitch", {}))
        mapping = quality.get("mapping", {}).get("ch", [])
        if len(mapping) != 2 or not all(
            abs(ch["rf_offset_hz"] - l) < 1
            and ch["frequency_sign"] == 1
            and ch["nyquist_zone"] == 1
            for ch, l in zip(mapping, lo)
        ):
            return dict(
                q,
                measurement_reference_verified=False,
                measurement_reference_note="补偿模型与机箱映射不符",
            )
        target = quality["target"]
        f0, f1, T = target["start_hz"], target["stop_hz"], target["duration_s"]
        wins = sorted(
            (c["delay_us"] * 1e-6, (c["delay_us"] + c["width_us"]) * 1e-6)
            for c in w["ch"]
            if c["enabled"]
        )
        if len(wins) == 1 or wins[1][0] <= wins[0][1]:
            wins = [[wins[0][0], max(x[1] for x in wins)]]
        rt = np.linspace(0, T, 4096)
        return dict(
            q,
            f0_hz=f0,
            f1_hz=f1,
            pulse_s=T,
            pulse_start_s=target["origin_s"],
            lfm_analysis_windows_s=wins,
            reference_time_s=rt,
            reference_frequency_hz=f0 + (f1 - f0) * rt / T,
        )
    if (
        not w["ch"][0]["enabled"]
        or w["ch"][1]["enabled"]
        or w["dac"]["nyquist"][0] != 1
    ):
        return dict(
            q,
            measurement_reference_verified=False,
            measurement_reference_note="通道配置与单路Nyquist1不符",
        )
    q["f0_hz"] += lo[0]
    q["f1_hz"] = q["f0_hz"] if cfg["mode"] == "CW" else q["f1_hz"] + lo[0]
    q["reference_frequency_hz"] = q["reference_frequency_hz"] + lo[0]
    if (
        min(q["f0_hz"], q["f1_hz"]) < capabilities["rf_band_hz"][0]
        or max(q["f0_hz"], q["f1_hz"]) > capabilities["rf_split_hz"]
    ):
        q.update(
            measurement_reference_verified=False,
            measurement_reference_note="超出机箱下频段",
        )
    return q
