"""Integrity and reference evidence attached to acquired samples."""

import numpy as np
from scipy.signal.windows import hann

from .spectral import policy, positions


def _chunks(size, n):
    return (slice(a, min(size, a + n)) for a in range(0, size, n))


def _finite_scalar(value):
    return isinstance(value, (int, float, np.integer, np.floating)) and np.isfinite(
        value
    )


def _edges(y, level, n):
    """All low runs including pulses that straddle chunk boundaries."""
    start = None
    for s in _chunks(len(y), n):
        mask = y[s] < level
        transition = np.diff(np.r_[start is not None, mask].astype(np.int8))
        for index in np.flatnonzero(transition):
            i = s.start + index
            if transition[index] > 0:
                start = i
            else:
                yield start, i
                start = None
    if start is not None:
        yield start, len(y)


def hop_triggers(c, cfg):
    cfg = {
        k: v
        for k, v in cfg.items()
        if k
        not in (
            "hop_trigger_times_s",
            "hop_all_trigger_times_s",
            "hop_trigger_evidence",
        )
    }
    if cfg.get("mode") != "HOP" or not cfg.get("scope_capture_ch2"):
        return cfg
    monitor = cfg.get("scope_monitor_channel", 2)
    channels = c.get("metadata", {}).get("channels", [])
    if isinstance(channels, dict):
        channels = [channels]
    marker = next((ch for ch in channels if ch.get("channel") == monitor), {})
    if not {"time_s", "voltage_v", "axis_interval_s"} <= marker.keys():
        return cfg
    t = np.asarray(marker["time_s"])
    y = np.asarray(marker["voltage_v"])
    dt = marker["axis_interval_s"]
    if t.ndim != 1 or t.shape != y.shape or not len(t) or not dt > 0:
        return cfg
    p = policy(cfg)
    chunksize = p["chunk_samples"]
    limit = p["max_hop_edges"]
    period = cfg.get("dwell_s")
    estimate = not _finite_scalar(period) or period <= 0
    for s in _chunks(len(t), chunksize):
        d = np.diff(t[max(0, s.start - 1) : s.stop])
        if not (np.isfinite(t[s]).all() and np.isfinite(y[s]).all()) or (d <= 0).any():
            return cfg
        if estimate and (abs(d - dt) > 0.01 * dt).any():
            return cfg
    low = float(y.min())
    span = float(y.max()) - low
    if span < 0.1:
        return cfg
    level = low + 0.3 * span
    if estimate:
        train = []
        for a, b in _edges(y, level, chunksize):
            if a == 0 or b == len(t):
                continue
            if t[a] <= 0:
                train = []
            if len(train) < 257:
                train.append((t[a], (b - a) * dt))
        if len(train) != 257 or train[0][0] > 0:
            return cfg
        times, widths = np.asarray(train).T
        intervals = np.diff(times)
        period = np.median(intervals)
        if (
            times[0] < -period
            or np.any(abs(intervals - period) > max(0.02 * period, 2 * dt))
            or np.any((widths < 0.02 * period) | (widths > 0.3 * period))
        ):
            return cfg
    retained = []
    prior = -np.inf
    detected = 0
    count = 0
    for a, b in _edges(y, level, chunksize):
        if not 0.02 * period <= (b - a) * dt <= 0.3 * period:
            continue
        edge = t[a]
        eligible = edge - prior > 0.4 * period
        prior = edge
        if not eligible:
            continue
        detected += 1
        if -period <= edge <= 0:
            retained = [edge]
            count = 1
        elif retained and edge > 0:
            count += 1
            if len(retained) < limit:
                retained.append(edge)
    boundaries = np.array(retained[:257])
    if len(boundaries) != 257 or np.any(
        abs(np.diff(boundaries) - period) > 0.02 * period
    ):
        return cfg
    source = cfg.get("scope_trigger_source", "CHANNEL")
    channel = cfg.get("scope_trigger_channel") if source.upper() != "AUX" else None
    evidence = dict(
        source=f"CAPTURE_CH{monitor}",
        monitor_channel=monitor,
        trigger_channel=channel,
        trigger_source=f"CHANnel{channel}" if channel else "AUX",
        capture_source=c.get("source", "UNKNOWN"),
        falling_level_v=level,
        first_edge_time_s=boundaries[0],
        all_detected_edges=detected,
        edges_after_anchor=count,
        retained_edges=len(retained),
        maximum_retained_edges=limit,
        edges_limited=count > len(retained),
        chunk_samples=chunksize,
    )
    if estimate:
        evidence["period_source"] = "measured_monitor_edges"
    return dict(
        cfg,
        dwell_s=period,
        hop_trigger_times_s=boundaries,
        hop_all_trigger_times_s=np.asarray(retained),
        hop_trigger_evidence=evidence,
    )


def paired_boundaries(c, q, start, T, p):
    md = c.get("metadata", {})
    marker_id = q.get("scope_monitor_channel")
    if not (
        c.get("source") == "REAL_SCOPE"
        and q.get("scope_reference_plane") == "direct_dac"
        and c.get("completion_verified")
        and md.get("completion_verified")
        and md.get("capture_id") == c["capture_id"]
        and q.get("scope_capture_ch2")
        and q.get("scope_trigger_source", "").upper() == "CHANNEL"
        and q.get("scope_trigger_channel") == marker_id
        and c.get("signal_channel") == q.get("scope_signal_channel")
        and c.get("signal_channel") != marker_id
        and len(md.get("channels", [])) == 2
    ):
        return False
    marker = md["channels"][1]
    fs = c["sample_rate_hz"]
    t = np.asarray(c["time_s"])
    y = np.asarray(c["voltage_v"])
    if (
        marker.get("channel") != marker_id
        or abs(marker.get("axis_interval_s", 0) * fs - 1) > 1e-5
    ):
        return False
    mt = np.asarray(marker.get("time_s", []))
    mv = np.asarray(marker.get("voltage_v", []))
    if mt.shape != t.shape or mv.shape != t.shape:
        return False
    flags = md.get("adc_clipped_status")
    if flags is not None:
        if len(flags) < marker_id or flags[marker_id - 1] != 0:
            return False
    else:
        rec = marker.get("record_evidence", {})
        if not rec.get("clipping_known") or rec.get("clipped_status") != 0:
            return False
    sign = {"POSITIVE": 1, "NEGATIVE": -1}.get(
        q.get("scope_trigger_slope", "").upper(), 0
    )
    if not sign or "scope_level_v" not in q or "pri_s" not in q:
        return False
    edges = []
    steps = []
    radius = min(0.05 * T, 250e-9, p["max_boundary_envelope_samples"] / (2 * fs))
    n = max(2, int(5e-9 * fs + 0.5))
    for k, expect in enumerate((start, start + T)):
        a, b = np.searchsorted(t, [expect - radius, expect + radius])
        if a == 0 or b == len(t) or b - a < 4 * n:
            return False
        z = mv[a:b]
        if not np.isfinite(z).all() or not np.all(abs(mt[a:b] - t[a:b]) <= 0.1 / fs):
            return False
        mean = np.convolve(z, np.ones(n) / n, "valid")
        diff = sign * (-1) ** k * (mean[n - 1 :] - mean[: len(mean) - n + 1])
        i = np.argmax(diff)
        step = diff[i]
        if step <= max(
            6 * 1.4826 * np.median(abs(diff - np.median(diff))),
            np.spacing(np.max(abs(z))),
        ):
            return False
        if k == 0 and (
            min(sign * (z[i : i + n] - q["scope_level_v"])) >= 0
            or max(sign * (z[i + n - 1 : i + 2 * n - 1] - q["scope_level_v"])) < 0
        ):
            return False
        edges.append(t[a + i + n - 1])
        steps.append(step)
    if (
        abs(edges[1] - edges[0] - T) > min(0.05 * T, 250e-9)
        or steps[1] < 0.25 * steps[0]
    ):
        return False
    offset = min(0.075 * T, 0.5 * (q["pri_s"] - T), 0.5e-6)
    n = min(p["max_stft_window_samples"], int(offset * fs))
    if n < 128:
        return False
    nfft = 1 << (n - 1).bit_length()
    freq = np.fft.rfftfreq(nfft, 1 / fs)[1:-1]
    w = hann(n, sym=False)

    def spectrum(a):
        block = y[a : a + n]
        return abs(np.fft.rfft((block - block.mean()) * w, nfft)[1:-1]) ** 2

    on = [
        edges[0] + offset,
        *[edges[0] + (edges[1] - edges[0]) * x for x in (0.25, 0.5, 0.75)],
        edges[1] - offset,
    ]
    for i, center in enumerate(on):
        off = edges[0] - offset if i < 3 else edges[1] + offset
        a, b = [int(np.floor((s - t[0]) * fs + 0.5)) - n // 2 for s in (center, off)]
        if min(a, b) < 0 or max(a, b) + n > len(y):
            return False
        rel = t[[a, a + n - 1]] - start
        if "reference_time_s" in q and "reference_frequency_hz" in q:
            expected = np.interp(
                rel,
                q["reference_time_s"],
                q["reference_frequency_hz"],
                left=np.nan,
                right=np.nan,
            )
        else:
            expected = q["f0_hz"] + (q["f1_hz"] - q["f0_hz"]) * (rel / T) ** (
                1 + (q["mode"] == "NLFM")
            )
        if not np.all((expected > 0) & (expected < fs / 2)):
            return False
        band = (freq >= min(expected) - 4 * fs / n) & (
            freq <= max(expected) + 4 * fs / n
        )
        inside = spectrum(a)
        if not band[np.argmax(inside)] or np.sum(inside[band]) <= 10 * max(
            np.sum(spectrum(b)[band]), np.finfo(float).tiny
        ):
            return False
    return True


def _rms_at(y, ix, width, chunk, scale):
    values = np.zeros(len(ix))
    for group in np.unique(ix // chunk):
        selected = (ix // chunk) == group
        a = max(0, group * chunk - width)
        b = min(len(y), (group + 1) * chunk + width)
        v = np.asarray(y[a:b], float) / scale
        prefix = np.r_[0.0, np.cumsum(v * v)]
        j = ix[selected] - a
        left = np.maximum(0, j - width // 2)
        right = np.minimum(len(v), j + (width - 1) // 2 + 1)
        values[selected] = (
            np.sqrt(np.maximum(0, prefix[right] - prefix[left]) / (right - left))
            * scale
        )
    return values


def integrity(c, cfg):
    p = policy(cfg)
    ev = dict.fromkeys(
        (
            "reference_model",
            "clipping",
            "analog_bandwidth",
            "capture_completion",
            "physical_connection",
            "calibration",
        ),
        "unknown",
    )
    reasons = []
    usage = dict(
        chunk_samples=p["chunk_samples"],
        statistics_full_record=True,
        boundary_envelope_sampled=False,
        boundary_envelope_samples=0,
    )
    r = dict(
        valid=False,
        complete=False,
        coverage_fraction=0.0,
        status="数据无效",
        reasons=reasons,
        measurement_limited=False,
        start_boundary_detected=False,
        end_boundary_detected=False,
        clipping_detected=False,
        sample_continuity=False,
        evidence=ev,
        resource_usage=usage,
    )

    def limited(reason):
        reasons.append(reason)
        r["measurement_limited"] = True

    if (
        not isinstance(c, dict)
        or not {"time_s", "voltage_v", "sample_rate_hz", "source", "capture_id"}
        <= c.keys()
    ):
        reasons.append("缺少采集字段")
        return r
    t, y = np.asarray(c["time_s"]), np.asarray(c["voltage_v"])
    fs = c["sample_rate_hz"]
    if (
        t.ndim != 1
        or t.shape != y.shape
        or t.dtype.kind not in "fiu"
        or y.dtype.kind not in "fiu"
        or len(t) < 128
        or not np.isscalar(fs)
        or not np.isfinite(fs)
        or fs <= 0
        or not c["capture_id"]
    ):
        reasons.append("样本、时间轴、采样率或采集编号无效")
        return r
    md = c.get("metadata", {})
    clipped = 0
    low, high = md.get("adc_min_v", np.nan), md.get("adc_max_v", np.nan)
    limits_known = _finite_scalar(low) and _finite_scalar(high) and high > low
    for s in _chunks(len(y), p["chunk_samples"]):
        tx = t[max(0, s.start - 1) : s.stop]
        v = y[s]
        if not np.isfinite(tx).all() or not np.isfinite(v).all():
            reasons.append("样本或时间轴存在非有限数值")
            return r
        d = np.diff(tx)
        if np.any(d <= 0) or np.any(
            abs(d - 1 / fs) > max(1e-5 / fs, np.spacing(np.max(abs(tx))) * 16)
        ):
            reasons.append("原始时间轴不连续或与实际采样率不一致")
            return r
        if limits_known:
            clipped += np.count_nonzero((v <= low) | (v >= high))
    r["sample_continuity"] = True
    peak = max(abs(float(y.max())), abs(float(y.min())))
    if float(y.max()) - float(y.min()) <= np.spacing(max(1, peak)):
        reasons.append("全零或恒定记录")
        return r
    r.update(valid=True, record_range_s=[t[0], t[-1] + 1 / fs], sample_count=len(t))
    if cfg.get("measurement_reference_verified"):
        ev["reference_model"] = "pass"
    elif "measurement_reference_verified" in cfg:
        limited(cfg.get("measurement_reference_note", "参考模型未验证"))
    if cfg.get("reference_model_mismatch"):
        ev["reference_model"] = "fail"
        limited("参考模型不匹配")
    for owner, field, evidence in (
        (c, "completion_verified", "capture_completion"),
        (md, "physical_connection_verified", "physical_connection"),
        (md, "calibration_verified", "calibration"),
    ):
        if owner.get(field):
            ev[evidence] = "pass"
    if md.get("calibration_failed"):
        ev["calibration"] = "fail"
        limited("校准失败")
    if limits_known or md.get("clipped") in (0, 1):
        r["clipping_detected"] = bool(md.get("clipped") or clipped / len(y) > 0.001)
        if limits_known:
            r["clipped_sample_fraction"] = clipped / len(y)
        ev["clipping"] = "fail" if r["clipping_detected"] else "pass"
        if r["clipping_detected"]:
            limited("波形存在削顶")
    else:
        limited("削顶状态未知")
    mode = cfg.get("mode", "").upper()
    freq = [cfg.get("f0_hz", 0), cfg.get("f1_hz", 0)]
    if mode == "HOP":
        freq.extend(cfg.get("frequencies_hz", []))
    if mode not in ("LFM", "NLFM", "CW", "HOP") or not np.isfinite(freq).all():
        reasons.append("分析类型或参考频率无效")
        r["valid"] = False
        return r
    if max(np.abs(freq)) >= fs / 2:
        limited("目标频率达到或超过 Nyquist 范围")
    bw = md.get("analog_bandwidth_hz", np.nan)
    if _finite_scalar(bw) and bw > 0:
        if max(np.abs(freq)) > bw:
            ev["analog_bandwidth"] = "fail"
            limited("目标频率超过示波器声明的模拟带宽")
        elif md.get("bandwidth_verified"):
            ev["analog_bandwidth"] = "pass"
        else:
            limited("实际通道带宽尚未验证")
    else:
        limited("未提供有效实际通道模拟带宽")
    pb = np.asarray(md.get("analog_passband_hz", []))
    target = (
        [freq[0]]
        if mode == "CW"
        else list(cfg.get("frequencies_hz", freq))
        if mode == "HOP"
        else freq
    )
    if (
        pb.shape == (2,)
        and pb.dtype.kind in "fiu"
        and np.isfinite(pb).all()
        and 0 <= pb[0] < pb[1]
        and target
        and min(abs(np.asarray(target))) < pb[0]
    ):
        ev["analog_bandwidth"] = "fail"
        limited("目标频率低于示波器通带下限")
    start = cfg.get("pulse_start_s", 0.0)
    T = cfg.get("pulse_s", np.nan)
    if not _finite_scalar(start) or (
        mode in ("LFM", "NLFM") and not (_finite_scalar(T) and T > 0)
    ):
        reasons.append("脉冲起点或脉宽无效")
        r["valid"] = False
        return r
    if mode == "CW":
        r.update(coverage_fraction=1.0, complete=True)
        if max(abs(np.asarray(freq))) * (t[-1] - t[0]) < 20:
            limited("稳态记录不足20个目标周期")
    elif mode == "HOP":
        times = cfg.get("hop_trigger_times_s", [])
        if len(times) == 257 and np.all(np.diff(times) > 0):
            overlap = max(0, min(t[-1] + 1 / fs, times[-1]) - max(t[0], times[0]))
            r.update(
                coverage_fraction=overlap / (times[-1] - times[0]),
                complete=t[0] <= times[0] + 1e-5 / fs
                and t[-1] + 1 / fs >= times[-1] - 1e-5 / fs,
            )
        else:
            limited("缺少257个实测驻留边界")
    else:
        end = start + T
        r.update(
            expected_range_s=[start, end],
            coverage_fraction=min(
                1, max(0, min(t[-1] + 1 / fs, end) - max(t[0], start)) / T
            ),
        )
        width = max(8, min(2048, int(fs * T / 200 + 0.5)))
        ix = []
        counts = []
        for limits in ((start, end), (start - 0.1 * T, start), (end, end + 0.1 * T)):
            a, b = np.searchsorted(t, limits)
            counts.append(b - a)
            ix.append(
                positions(a, b - 1, min(b - a, p["max_boundary_envelope_samples"]))
            )
        if counts[0] == 0:
            reasons.append("记录未覆盖目标脉冲")
            r["status"] = "仅局部数据"
            return r
        env, pre, post = [_rms_at(y, i, width, p["chunk_samples"], peak) for i in ix]
        ref = np.median(env)
        on = env > 0.4 * ref
        leading = (
            counts[1] >= width
            and np.any(on & (t[ix[0]] < start + 0.1 * T))
            and np.median(pre) < 0.2 * ref
        )
        trailing = (
            counts[2] >= width
            and np.any(on & (t[ix[0]] > end - 0.1 * T))
            and np.median(post) < 0.2 * ref
        )
        usage.update(
            boundary_envelope_sampled=max(counts) > p["max_boundary_envelope_samples"],
            boundary_envelope_samples=sum(map(len, ix)),
        )
        r["pulse_boundary_method"] = "wideband_rms"
        covered = r["coverage_fraction"] >= 1 - 1e-10
        if (
            covered
            and not (leading and trailing)
            and not r["measurement_limited"]
            and ev["reference_model"] == "pass"
            and paired_boundaries(c, cfg, start, T, p)
        ):
            leading = trailing = True
            r["pulse_boundary_method"] = "paired_trigger_and_in_band_power"
        r.update(
            start_boundary_detected=leading,
            end_boundary_detected=trailing,
            complete=bool(covered and leading and trailing),
        )
        if not r["complete"]:
            reasons.append("未同时确认脉冲起止边界，仅允许局部分析")
    r["status"] = (
        "测量条件受限"
        if r["measurement_limited"]
        else "已计算，未设置验收门限"
        if r["complete"]
        else "仅局部数据"
    )
    return r
