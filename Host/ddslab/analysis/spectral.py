"""Bounded spectral ridge extraction and fits. Frequencies are Hz, time is seconds."""

import numpy as np
from scipy.interpolate import interp1d
from scipy.optimize import minimize_scalar
from scipy.signal.windows import hann


def policy(cfg):
    p = dict(
        chunk_samples=262144,
        max_fft_samples=1048576,
        max_spectrum_frames=32,
        max_stft_frames=800,
        max_stft_window_samples=8192,
        max_lfm_frames=4096,
        max_boundary_envelope_samples=65536,
        max_hop_edges=8192,
    )
    for k, v in cfg.get("analysis_limits", {}).items():
        minimum = dict(
            chunk_samples=128,
            max_fft_samples=128,
            max_stft_window_samples=128,
            max_lfm_frames=16,
            max_stft_frames=16,
            max_boundary_envelope_samples=256,
            max_hop_edges=257,
        ).get(k, 1)
        if k not in p or not np.isfinite(v) or v != int(v) or not minimum <= v <= p[k]:
            raise ValueError(f"invalid analysis_limits.{k}")
        p[k] = int(v)
    p["max_stft_window_samples"] = floor_power(p["max_stft_window_samples"])
    return p


def floor_power(n):
    return 2 ** int(np.floor(np.log2(n)))


def window_size(count, p):
    return max(64, min(p["max_stft_window_samples"], floor_power(count / 16)))


def positions(first, last, n):
    return np.floor(np.linspace(first, last, n) + 0.5).astype(np.intp)


def rsquared(y, pred):
    den = np.sum((y - y.mean()) ** 2)
    return (
        1 - np.sum((y - pred) ** 2) / den
        if den > np.spacing(max(1.0, np.sum(y * y)))
        else np.nan
    )


def peak_offset(mag, i):
    if not 0 < i < len(mag) - 1:
        return 0.0
    a, b, c = np.log(np.maximum(mag[i - 1 : i + 2], np.finfo(float).tiny))
    den = a - 2 * b + c
    return float(np.clip(0.5 * (a - c) / den, -0.5, 0.5)) if den < 0 else 0.0


def ridge(y, fs, N, budget, band=None, display=True):
    hop = N // 4
    count = (len(y) - N) // hop + 1
    starts = (
        positions(0, len(y) - N, budget) if count > budget else np.arange(count) * hop
    )
    window = hann(N, sym=False)
    freq = np.fft.rfftfreq(4 * N, 1 / fs)
    bins = positions(0, len(freq) - 1, min(2049, len(freq)))
    search = (
        freq > 0
        if band is None
        else ((freq > 0) & (freq >= band[0]) & (freq <= band[1]))
    )
    ix = np.flatnonzero(search)
    track = np.full(len(starts), np.nan)
    snr = np.zeros_like(track)
    energy = np.zeros_like(track)
    power = np.zeros((len(bins), len(starts)), np.float32) if display else None
    for j, a in enumerate(starts):
        block = np.asarray(y[a : a + N], float)
        block = block - block.mean()
        mag = np.abs(np.fft.rfft(window * block, 4 * N))
        energy[j] = np.sqrt(np.mean(block**2))
        if display:
            power[:, j] = mag[bins]
        if len(ix):
            i = ix[np.argmax(mag[ix])]
            snr[j] = 20 * (
                np.log10(max(mag[i], np.finfo(float).tiny))
                - np.log10(max(np.median(mag[1:]), np.finfo(float).tiny))
            )
            if 0 < i < len(freq) - 1 and mag[i] > 0:
                track[j] = (i + peak_offset(mag, i)) * fs / (4 * N)
    good = np.isfinite(track) & (snr >= 12) & (energy >= 0.15 * max(energy))
    result = dict(
        time_s=(starts + (N - 1) / 2) / fs,
        frequency_hz=track,
        energy=energy,
        track_snr_db=snr,
        valid_track=good,
        available_frames=count,
        processed_frames=len(starts),
        frame_subsampled=count > budget,
        hop_samples=np.diff(starts),
        nfft=4 * N,
        window_samples=N,
    )
    if display:
        safe = np.maximum(power, np.finfo(np.float32).tiny)
        result.update(
            stft_frequency_hz=freq[bins], stft_db=20 * np.log10(safe / safe.max())
        )
    return result


def smooth_mask(f, fs, N, B):
    padded = np.pad(f, 2, constant_values=np.nan)
    import warnings

    with warnings.catch_warnings():
        warnings.simplefilter("ignore", RuntimeWarning)
        median = np.nanmedian(
            np.lib.stride_tricks.sliding_window_view(padded, 5), axis=1
        )
    return abs(f - median) <= max(4 * fs / N, 0.1 * abs(B))


def runs(t, f, idx, B):
    if len(idx) < 8:
        raise ValueError("参考频带内有效实测轨迹不足")
    breaks = (np.diff(t[idx]) > 3 * np.median(np.diff(t))) | (
        np.sign(B) * np.diff(f[idx]) < -0.15 * abs(B)
    )
    return [
        part for part in np.split(idx, np.flatnonzero(breaks) + 1) if len(part) >= 8
    ]


def align_nlfm(t, f, good, cfg):
    T = cfg["pulse_s"]
    if "reference_time_s" in cfg and "reference_frequency_hz" in cfg:
        rt, rf = (
            np.asarray(cfg["reference_time_s"]),
            np.asarray(cfg["reference_frequency_hz"]),
        )
    elif cfg.get("nlfm_model", "").lower() == "quadratic":
        rt = np.linspace(0, T, 4097)
        rf = cfg["f0_hz"] + (cfg["f1_hz"] - cfg["f0_hz"]) * (rt / T) ** 2
    else:
        raise ValueError("缺少本次 NLFM 参考曲线")
    B = rf[-1] - rf[0]
    if B == 0 or np.any(np.sign(B) * np.diff(rf) < 0) or not np.all(np.isfinite(rf)):
        raise ValueError("NLFM参考曲线须单调且有限")
    idx = np.flatnonzero(good & (f >= rf.min()) & (f <= rf.max()))
    parts = runs(t, f, idx, B)
    if not parts:
        raise ValueError("没有可识别的连续扫频")
    chosen = max(parts, key=lambda i: np.ptp(t[i]))
    if np.ptp(t[chosen]) < 0.1 * T or np.ptp(f[chosen]) < 0.1 * abs(B):
        raise ValueError("扫频片段过短")
    uf, ii = np.unique(rf, return_index=True)
    initial = np.median(t[chosen] - np.interp(f[chosen], uf, rt[ii]))
    model = interp1d(rt, rf, fill_value="extrapolate")

    def cost(o):
        return np.mean(((f[chosen] - model(t[chosen] - o)) / B) ** 2)

    best = minimize_scalar(
        cost,
        bounds=(initial - 0.1 * T, initial + 0.1 * T),
        method="bounded",
        options={"xatol": max(T * 1e-8, np.finfo(float).eps)},
    )
    if not np.isfinite(best.fun) or best.fun >= 0.15**2:
        raise ValueError("实测轨迹与NLFM参考不符")
    selected = np.zeros(len(t), bool)
    selected[chosen] = True
    return dict(
        origin_s=best.x,
        selected=selected,
        normalized_alignment_rms=np.sqrt(best.fun),
        observed_time_range_s=t[chosen[[0, -1]]],
        reference_duration_s=T,
    )


def lfm_track(y, fs, p):
    if len(y) < 256:
        raise ValueError("LFM 分段至少需 256 点")
    N = window_size(len(y), p)
    total = len(y) // N
    trim = int(total * 0.05)
    n = total - 2 * trim
    frames = positions(trim, total - 1 - trim, min(n, p["max_lfm_frames"]))
    window = np.kaiser(N, 6)
    dc = np.mean(y, dtype=float)
    freq = []
    for j in frames:
        mag = np.abs(np.fft.rfft((y[j * N : j * N + N] - dc) * window, 4 * N))
        i = np.argmax(mag)
        freq.append((i + peak_offset(mag, i)) * fs / (4 * N))
    return dict(
        time_s=(frames + 0.5) * N / fs,
        frequency_hz=np.asarray(freq),
        window_samples=N,
        removed_dc_v=dc,
        nfft=4 * N,
        resource_usage=dict(
            input_samples=len(y),
            available_frames=total,
            edge_trimmed_frames=n,
            processed_frames=len(frames),
            frame_subsampled=len(frames) < n,
            frame_indices=frames + 1,
            maximum_fft_samples=4 * N,
            spectrogram_matrix_allocated=False,
        ),
    )


def lfm_toolkit(t, y, fs, cfg):
    p = policy(cfg)
    T = cfg["pulse_s"]
    start = cfg.get("pulse_start_s", 0)
    f0 = cfg["f0_hz"]
    B = cfg["f1_hz"] - f0
    if not B or T <= 0:
        raise ValueError("LFM带宽和脉宽必须非零")
    slope = B / T
    bounds = np.atleast_2d(cfg.get("lfm_analysis_windows_s", [start, start + T]))
    if (
        bounds.shape[1] != 2
        or not 1 <= len(bounds) <= 32
        or not np.isfinite(bounds).all()
        or np.any(np.diff(bounds) <= 0)
    ):
        raise ValueError("LFM分段时间范围无效")
    segments = []
    arrays = {
        k: []
        for k in ("time_s", "frequency_hz", "ideal_hz", "fit_hz", "fit_residual_hz")
    }
    budgets = []
    for left, right in bounds:
        a, b = np.searchsorted(t, [left, right])
        track = lfm_track(y[a:b], fs, p)
        times = track["time_s"] + t[a]
        f = track["frequency_hz"]
        duration = right - left
        bw = slope * duration
        coeff = np.polyfit(times - left, f, 1)
        fit = np.polyval(coeff, times - left)
        ideal = f0 + slope * (times - start)
        e = f - fit
        ei = f - ideal
        fit_only = cfg.get("analysis_fit_only", False)
        norm = abs(B if fit_only else bw)
        peak = np.max(abs(e))
        rms = np.sqrt(np.mean(e**2))
        m = dict(
            linearity_max_over_bandwidth=peak / norm,
            linearity_percent=100 * peak / norm,
            linearity_rms_hz=rms,
            linearity_max_hz=peak,
            linearity_normalized_rms=rms / norm,
            fitted_slope_hz_per_s=coeff[0],
            fitted_start_hz=coeff[1],
            fitted_end_hz=np.polyval(coeff, duration),
            fitted_bandwidth_hz=coeff[0] * duration,
            fitted_R2=rsquared(f, fit),
            effective_fit_time_range_s=times[[0, -1]],
        )
        width = fs / track["window_samples"]
        if fit_only:
            m["normalization_bandwidth_hz"] = norm
            reliable = abs(coeff[0] * duration) > 4 * width and m["fitted_R2"] > 0.8
        else:
            m.update(
                ideal_slope_hz_per_s=slope,
                slope_relative_error=(coeff[0] - slope) / abs(slope),
                ideal_rms_error_hz=np.sqrt(np.mean(ei**2)),
                ideal_max_error_hz=np.max(abs(ei)),
            )
            reliable = np.all(abs(ei) < max(0.1 * abs(bw), 4 * width))
        for key, values in zip(arrays, (times, f, ideal, fit, e)):
            arrays[key].extend([*values, np.nan])
        budgets.append(track["resource_usage"])
        segments.append(
            dict(
                requested_window_s=[left, right],
                bandwidth_hz=bw,
                metrics=m,
                track_in_expected_band=bool(reliable),
                window_samples=track["window_samples"],
                nfft=track["nfft"],
                fft_bin_hz=fs / track["nfft"],
                removed_dc_v=track["removed_dc_v"],
                window_resolution_hz=width,
                retained_slices=len(f),
            )
        )
    metrics = (
        segments[0]["metrics"]
        if len(segments) == 1
        else dict(
            segments=len(segments),
            worst_linearity_max_over_bandwidth=max(
                s["metrics"]["linearity_max_over_bandwidth"] for s in segments
            ),
            worst_linearity_percent=max(
                s["metrics"]["linearity_percent"] for s in segments
            ),
        )
    )
    return dict(
        **{k: np.asarray(v) for k, v in arrays.items()},
        metrics=metrics,
        segments=segments,
        reliable=all(s["track_in_expected_band"] for s in segments),
        parameters=dict(
            window="Kaiser beta 6",
            sampling_rate_hz=fs,
            overlap_samples=0,
            edge_fraction=0.05,
        ),
        resource_usage=dict(
            segments=budgets,
            frame_subsampled=any(s["frame_subsampled"] for s in budgets),
            processed_frames=sum(s["processed_frames"] for s in budgets),
        ),
    )
