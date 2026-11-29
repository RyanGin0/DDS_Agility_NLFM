"""Analyze captured data with bounded temporary storage and an explicit reference."""

import numpy as np
from scipy.signal.windows import hann

from .spectral import (
    align_nlfm,
    floor_power,
    lfm_toolkit,
    peak_offset,
    policy,
    ridge,
    rsquared,
    smooth_mask,
    window_size,
)
from .evidence import integrity, hop_triggers


def _fail(r, text, status="算法未能可靠提取"):
    r.update(status=status, metrics={}, valid=False)
    r["warnings"].append(text)
    return r


def _cw(r, t, y, fs, q, md, p):
    window = q.get("cw_steady_window_s", [t[0], t[-1] + 1 / fs])
    if "cw_steady_window_s" not in q and q.get("pulse_s", 0) > 0:
        window = q.get("pulse_start_s", 0) + np.array([0.05, 0.95]) * q["pulse_s"]
    if len(window) != 2 or not np.isfinite(window).all() or window[0] >= window[1]:
        raise ValueError("CW稳态窗口无效")
    a, b = np.searchsorted(t, window)
    count = b - a
    limited = count > p["max_fft_samples"]
    if limited:
        a += (count - p["max_fft_samples"]) // 2
        b = a + p["max_fft_samples"]
    covered = t[0] <= window[0] + 1e-5 / fs and t[-1] + 1 / fs >= window[1] - 1e-5 / fs
    n = b - a
    r["resource_usage"]["cw"] = dict(
        available_samples=count,
        analyzed_samples=n,
        limited=limited,
        selected_sample_range=[a + 1, b],
    )
    f0 = q["f0_hz"]
    if n < 128 or n * f0 / fs < 20:
        return _fail(r, "有效CW稳态窗口不足128点或20周期", "测量条件受限")
    if not covered or limited:
        r["status"] = "测量条件受限"
        r["warnings"].append("CW仅分析稳态窗口内已捕获的连续子段")
    df = fs / n
    power = abs(np.fft.rfft((y[a:b] - np.mean(y[a:b])) * hann(n, sym=False))) ** 2
    f = np.fft.rfftfreq(n, 1 / fs)
    requested = q.get("analysis_band_hz", [df, fs / 2])
    bw = md.get("analog_bandwidth_hz", fs / 2)
    if not (np.isscalar(bw) and np.isfinite(bw) and bw > 0):
        bw = fs / 2
    if (
        len(requested) != 2
        or not np.isfinite(requested).all()
        or requested[0] >= requested[1]
    ):
        raise ValueError("CW分析频带无效")
    band = [max(df, requested[0]), min(requested[1], fs / 2, bw)]
    allowed = (f >= band[0]) & (f <= band[1])
    tol = max(10 * df, 0.001 * abs(f0))
    near = allowed & (abs(f - f0) <= tol)
    if not allowed.any():
        return _fail(r, "分析频带不与 FFT 相交", "数据无效")
    if not near.any():
        return _fail(r, "目标载频不在分析频带内", "测量条件受限")
    i = np.argmax(np.where(near, power, 0))
    indices = np.arange(len(f))
    carrier = power[(abs(indices - i) <= 4) & (indices >= 1)].sum()
    if carrier <= 0:
        return _fail(r, "载频功率为零")
    spur_band = allowed & (abs(indices - i) > 8) & (indices >= 4)
    k = np.argmax(np.where(spur_band, power, 0))
    spur = (
        power[(abs(indices - k) <= 4) & spur_band].sum()
        if power[k] > 0 and spur_band[k]
        else np.nan
    )
    base = near & (abs(indices - i) > 8)
    tiny = np.finfo(float).tiny
    prom = (
        10
        * (np.log10(max(power[i], tiny)) - np.log10(max(np.median(power[base]), tiny)))
        if base.any()
        else np.nan
    )
    r.update(
        spectrum_frequency_hz=f,
        spectrum_db=10 * np.log10(np.maximum(power, tiny) / carrier),
    )
    r["parameters"].update(
        sampling_rate_hz=fs,
        fft_length=n,
        fft_bin_hz=df,
        window="periodic Hann",
        analysis_band_hz=band,
        requested_analysis_band_hz=requested,
        declared_analog_bandwidth_hz=bw,
        requested_time_window_s=window,
        actual_time_window_s=[t[a], t[b - 1] + 1 / fs],
        carrier_peak_to_local_median_db=prom,
        carrier_search_tolerance_hz=tol,
        minimum_carrier_prominence_db=12,
        steady_window_fully_covered=covered,
        steady_window_fully_analyzed=covered and not limited,
        analysis_window_limited_by_budget=limited,
    )
    if not np.isfinite(prom) or prom < 12:
        return _fail(r, "指定稳态窗口内没有可靠 CW 载频")
    carrier_hz = (i + peak_offset(power, i)) * df
    with np.errstate(divide="ignore"):
        dbc = 10 * np.log10(spur / carrier)
        noise = (
            10 * np.log10(np.median(power[spur_band]) / carrier)
            if spur_band.any()
            else np.nan
        )
    r.update(
        valid=True,
        metrics=dict(
            carrier_frequency_hz=carrier_hz,
            frequency_error_hz=carrier_hz - f0,
            largest_spur_hz=f[k] if np.isfinite(spur) else np.nan,
            largest_spur_dbc=dbc,
            sfdr_db=-dbc,
            median_noise_bin_dbc=noise,
            record_duration_s=n / fs,
        ),
    )
    return r


def _hops(r, q, good):
    f = np.asarray(q.get("frequencies_hz", []))
    if len(f) != 256:
        return _fail(r, "本次参考表不是256个驻留条目", "数据无效")
    times = q.get("hop_trigger_times_s", [])
    m = r["metrics"]
    r.update(valid=True, ideal_sequence_hz=f)
    m["expected_entries"] = 256
    if len(times) != 257:
        m["sequence_coverage_fraction"] = 0.0
        r["status"] = "测量条件受限"
        r["warnings"].append("外部输入触发时刻未知，仅提供时频诊断")
        return r
    t, track = r["time_s"], r["frequency_hz"]

    def interval(a, b):
        use = good & (t >= a) & (t < b)
        return np.median(track[use]) if use.sum() >= 2 else np.nan

    actual = np.array([interval(a, b) for a, b in zip(times, times[1:])])
    valid = np.isfinite(actual)
    error = actual - f
    tol = r["parameters"]["window_resolution_hz"]
    r.update(
        measured_sequence_hz=actual, sequence_error_hz=error, dwell_s=np.diff(times)
    )
    m.update(
        detected_entries=int(valid.sum()),
        sequence_coverage_fraction=valid.mean(),
        frequency_rms_error_hz=np.sqrt(np.mean(error[valid] ** 2))
        if valid.any()
        else np.nan,
        frequency_max_error_hz=max(abs(error[valid]), default=np.nan),
        frequency_error_tolerance_hz=tol,
        entries_within_resolution=int(np.sum(abs(error) <= tol)),
        order_consistent_at_resolution=bool(np.all(abs(error) <= tol)),
    )
    if "dwell_s" in q:
        diff = r["dwell_s"] - q["dwell_s"]
        m.update(
            dwell_rms_error_s=np.sqrt(np.mean(diff**2)),
            dwell_max_error_s=max(abs(diff)),
        )
    if not valid.all():
        r["status"] = "仅局部数据"
    extra = q.get("hop_all_trigger_times_s", [])
    if (
        len(extra) > 257
        and "hop_mode" in q
        and q.get("scope_reference_plane") == "chassis_rf"
    ):
        from ..planning import hop_forecast

        table = np.asarray(q["hop_table_hz"])
        codes = hop_forecast(
            q["hop_mode"], q["seed"], q["codes"], len(extra) - 1, len(table)
        )
        extra_track = np.array(
            [interval(a, b) for a, b in zip(extra[256:], extra[257:])]
        )
        target = table[np.array(codes[256:]) - 1]
        checked = int(np.isfinite(extra_track).sum())
        matching = int(np.sum(abs(extra_track - target) <= tol))
        m.update(
            additional_intervals_checked=checked,
            additional_intervals_matching=matching,
            continuation_matches_mode=bool(checked and matching == checked),
        )
    return r


def analyze(capture, cfg):
    q = hop_triggers(capture, cfg)
    evidence = integrity(capture, q)
    p = policy(q)
    r = dict(
        status=evidence["status"],
        valid=False,
        quality_pass=False,
        capture_id=capture.get("capture_id", ""),
        source=capture.get("source", "UNKNOWN"),
        config=q,
        input_config=q,
        metrics={},
        parameters={},
        integrity=evidence,
        input_integrity=evidence,
        warnings=list(evidence["reasons"]),
        resource_usage=dict(
            policy=p, raw_samples_preserved=True, integrity=evidence["resource_usage"]
        ),
    )
    if not evidence["valid"]:
        return r
    current = (
        capture.get(
            "acquisition_origin", capture.get("metadata", {}).get("acquisition_origin")
        )
        == "existing_scope_record"
    )
    if not q.get("measurement_reference_verified", True) and not current:
        return r
    t = np.asarray(capture["time_s"])
    y = np.asarray(capture["voltage_v"])
    fs = capture["sample_rate_hz"]
    mode = q["mode"].upper()
    par = r["parameters"]
    par.update(
        time_alignment_s=0.0,
        display_full_record=current,
        input_sample_count=len(t),
        input_time_range_s=t[[0, -1]],
        acceptance_thresholds="未设置工程验收门限",
    )
    if mode == "CW":
        return _cw(r, t, y, fs, q, capture.get("metadata", {}), p)
    start = q.get("pulse_start_s", 0.0)
    a, b = (
        (0, len(t))
        if mode == "HOP" or current
        else np.searchsorted(t, [start, start + q["pulse_s"]])
    )
    if b - a < 256:
        return _fail(r, "有效窗口不足256个样本")
    N = window_size(b - a, p)
    lo, hi = sorted([q["f0_hz"], q["f1_hz"]])
    if mode == "HOP":
        if len(q.get("hop_trigger_times_s", [])) == 257:
            N = min(
                N,
                max(
                    64,
                    floor_power(
                        max(1, fs * min(np.diff(q["hop_trigger_times_s"])) / 4)
                    ),
                ),
            )
        freq = q.get("frequencies_hz", [])
        if len(freq):
            lo, hi = min(lo, min(freq)), max(hi, max(freq))
    margin = max(4 * fs / N, 0.05 * (hi - lo))
    st = ridge(
        y[a:b],
        fs,
        N,
        p["max_stft_frames"],
        None if current else [lo - margin, hi + margin],
    )
    times = st["time_s"] + t[a]
    track = st["frequency_hz"]
    good = st["valid_track"]
    if mode != "HOP" and good.sum() > 5:
        good = good & smooth_mask(track, fs, N, hi - lo)
    r.update(
        time_s=times,
        frequency_hz=track,
        valid_track=good,
        track_snr_db=st["track_snr_db"],
        stft_frequency_hz=st["stft_frequency_hz"],
        stft_db=st["stft_db"],
    )
    par.update(
        window="periodic Hann",
        window_samples=N,
        nfft=4 * N,
        fft_bin_hz=fs / (4 * N),
        sampling_rate_hz=fs,
        window_resolution_hz=fs / N,
        hop_samples=st["hop_samples"],
        minimum_peak_to_median_db=12,
    )
    r["resource_usage"]["stft"] = {
        **{
            k: st[k]
            for k in ("available_frames", "processed_frames", "frame_subsampled")
        },
        "analysis_sample_range": [a + 1, b],
    }
    r["metrics"]["valid_trajectory_fraction"] = good.mean()
    if good.sum() < 5 or (good.mean() < 0.5 and not (current and mode != "HOP")):
        return _fail(r, "频谱峰显著性、能量或连续性不足")
    if mode == "HOP":
        return _hops(r, q, good)
    T = q["pulse_s"]
    B = q["f1_hz"] - q["f0_hz"]
    unbound = current and not q.get("analysis_origin_explicit")
    fit_only = unbound and mode == "LFM"
    try:
        if unbound and mode == "NLFM":
            alignment = align_nlfm(times, track, good, q)
            start = alignment["origin_s"]
            q = {**q, "pulse_start_s": start}
            ev = integrity(capture, q)
            r.update(
                config=q,
                integrity=ev,
                status=ev["status"],
                warnings=list(ev["reasons"]),
            )
            r["resource_usage"]["integrity"] = ev["resource_usage"]
            good &= alignment["selected"]
            par.update(automatic_alignment=alignment, time_alignment_s=start)
        if fit_only:
            active = good & (st["energy"] >= 0.5 * max(st["energy"]))
            edges = np.diff(np.r_[False, active, False].astype(int))
            first, last = np.where(edges == 1)[0], np.where(edges == -1)[0] - 1
            if not len(first):
                raise ValueError("没有连续有效LFM轨迹")
            j = np.argmax(last - first)
            if last[j] - first[j] < 4:
                raise ValueError("有效LFM轨迹不足5帧")
            bounds = [times[first[j]] + N / (2 * fs), times[last[j]] - N / (2 * fs)]
            if np.diff(bounds)[0] * fs < 256:
                raise ValueError("有效LFM窗口不足256点")
            par.update(
                automatic_window=dict(
                    time_range_s=bounds,
                    candidate_runs=len(first),
                    complete_pulse_verified=False,
                ),
                reference_binding="Unbound current scope record; no ideal overlay",
            )
            q = {
                **q,
                "pulse_start_s": bounds[0],
                "lfm_analysis_windows_s": bounds,
                "analysis_fit_only": True,
            }
        if mode == "NLFM":
            rel = times - start
            if "reference_time_s" in q and "reference_frequency_hz" in q:
                ideal = np.interp(
                    rel,
                    q["reference_time_s"],
                    q["reference_frequency_hz"],
                    left=np.nan,
                    right=np.nan,
                )
            elif q.get("nlfm_model", "").lower() == "quadratic":
                ideal = q["f0_hz"] + B * (rel / T) ** 2
            else:
                return _fail(r, "缺少本次编译对应的 NLFM 参考", "测量条件受限")
            good &= np.isfinite(ideal)
            if current:
                good &= (rel >= 0) & (rel < T)
            if good.sum() < 5:
                return _fail(r, "有效参考样本不足")
            error = track - ideal
            rms = np.sqrt(np.mean(error[good] ** 2))
            r.update(valid=True, ideal_hz=ideal, error_hz=error, valid_track=good)
            r["metrics"].update(
                ideal_R2=rsquared(track[good], ideal[good]),
                ideal_rms_error_hz=rms,
                ideal_max_error_hz=max(abs(error[good])),
                normalized_rms_error=rms / max(abs(B), np.finfo(float).eps),
                effective_fit_time_range_s=times[good][[0, -1]],
            )
            return r
        fit = lfm_toolkit(t, y, fs, q)
        r.update(stft_time_s=times, lfm_segments=fit["segments"])
        par["lfm_linearity"] = fit["parameters"]
        r["resource_usage"]["lfm"] = fit["resource_usage"]
        for key in ("time_s", "frequency_hz", "fit_hz"):
            r[key] = fit[key]
        r["valid_track"] = np.isfinite(r["frequency_hz"])
        if not fit["reliable"]:
            return _fail(r, "LFM轨迹偏离参考，无法可靠提取线性度")
        r.update(valid=True, metrics=fit["metrics"])
        if fit_only:
            f = r["frequency_hz"][r["valid_track"]]
            margin = max(0.05 * abs(B), 4 * fs / N)
            mismatch = abs(r["metrics"]["fitted_slope_hz_per_s"] - B / T) * T > max(
                0.1 * abs(B), 8 * fs / N
            )
            if mismatch or np.mean((f < lo - margin) | (f > hi + margin)) > 0.1:
                par.update(reference_mismatch=True, measured_fit=r["metrics"])
                r.update(metrics={}, status="实测记录与配置不一致")
            else:
                r["status"] = "仅局部数据"
        else:
            r.update(
                ideal_hz=fit["ideal_hz"],
                error_hz=fit["frequency_hz"] - fit["ideal_hz"],
                fit_residual_hz=fit["fit_residual_hz"],
            )
            if fit["resource_usage"]["frame_subsampled"]:
                r["status"] = "测量条件受限"
    except ValueError as exc:
        return _fail(r, str(exc))
    return r
