"""Independent analyses corresponding to main_linear and NLFM_R2.

LFM linearity methods adapted from Shangyuan Li, LONMP, Tsinghua University
(2012–2026), version 2.0. Functions accept measured voltage and explicit SI units.
"""

import numpy as np
from scipy.optimize import minimize_scalar
from scipy.signal import hilbert
from .spectral import floor_power, peak_offset, ridge, rsquared, runs, smooth_mask


def _vector(signal, fs):
    x = np.asarray(signal)
    if (
        x.ndim != 1
        or x.dtype.kind not in "fiu"
        or not np.isfinite(x).all()
        or len(x) < 2
        or not np.isfinite(fs)
        or fs <= 0
    ):
        raise ValueError(
            "expected a finite real voltage vector and positive sample rate"
        )
    return x.astype(float, copy=False)


def _power_above(n):
    return 1 << (int(n) - 1).bit_length()


def lfm_estimate_delay(x, fs, f0, f1, tau):
    a = hilbert(x - x.mean())
    n = len(x)
    t = np.arange(n) / fs
    slope = (f1 - f0) / tau

    def reference(u):
        return np.exp(2j * np.pi * (f0 * u + 0.5 * slope * u * u))

    nfft = _power_above(2 * n)
    corr = abs(
        np.fft.ifft(np.fft.fft(a, nfft) * np.fft.fft(reference(t), nfft).conj())[:n]
    )
    i = int(corr.argmax())

    def linear_offset(v, i):
        if i == 0 or i == len(v) - 1:
            return 0.0
        l, c, r = v[i - 1 : i + 2]
        return (
            np.clip(0.5 * (l - r) / (l - 2 * c + r), -0.5, 0.5)
            if l - 2 * c + r < 0
            else 0.0
        )

    d = coarse = i + linear_offset(corr, i)

    def demod(delay):
        u = t - delay / fs
        mask = (u >= 0) & (u <= tau)
        if mask.sum() < 4:
            raise ValueError("too few aligned chirp samples")
        return u[mask], a[mask] * reference(u[mask]).conj()

    for _ in range(2):
        _, z = demod(d)
        freq = abs(np.fft.fft(z * np.hanning(len(z)))[: len(z) // 2])
        j = int(freq.argmax())
        d -= (j + linear_offset(freq, j)) * fs * fs / (len(z) * slope)
    u, z = demod(d)
    d -= np.polyfit(u, np.unwrap(np.angle(z)), 1)[0] * fs / (2 * np.pi * slope)
    u, z = demod(d)
    return dict(
        Delay=d,
        DelayTime=d / fs,
        Phase0=np.angle(np.sum(z[u <= max(0.02 * tau, 1 / fs)])),
        Amplitude=np.mean(abs(z)),
        CorrPeak=corr[i] / len(z),
        CoarseDelay=coarse,
    )


def lfm_prepare_signal(
    signal, fs, f0, f1, tau, *, extract=None, align=True, threshold=0.05
):
    x = _vector(signal, fs)
    n = int(fs * tau + 0.5)
    if n < 2 or len(x) < n:
        raise ValueError("record shorter than pulse")
    if extract is None:
        extract = len(x) > n * 1.01
    offset = 0
    if extract:
        env = abs(hilbert(x - x.mean()))
        runs_ = np.diff(np.r_[False, env > threshold * env.max(), False].astype(int))
        first, last = np.where(runs_ == 1)[0], np.where(runs_ == -1)[0] - 1
        if not len(first):
            raise ValueError("no pulse above threshold")
        j = np.argmax(last - first)
        offset = int(np.clip((first[j] + last[j]) // 2 - n // 2 + 1, 0, len(x) - n))
        x = x[offset : offset + n]
    est = lfm_estimate_delay(x, fs, f0, f1, tau)
    local = est["Delay"]
    if align:
        a = int(np.clip(np.floor(local + 0.5), 0, len(x) - n))
        x = x[a : a + n]
        local -= a
    est.update(Delay=est["Delay"] + offset, DelayTime=(est["Delay"] + offset) / fs)
    return (
        x,
        est,
        dict(
            Offset=offset,
            Extracted=extract,
            Aligned=align,
            LocalDelay=local,
            LocalDelayTime=local / fs,
        ),
    )


def _linearity(t, f, f0, B, tau, edge, ref_line, delay):
    if B == 0 or tau <= 0 or not 0 <= edge < 0.5:
        raise ValueError("invalid bandwidth, duration or trim")
    n = int(len(t) * edge)
    t = t[n : len(t) - n]
    f = f[n : len(f) - n]
    if len(t) < 2:
        raise ValueError("insufficient frequency estimates")
    if ref_line == "fit":
        ref = np.polyval(np.polyfit(t, f, 1), t)
    elif ref_line == "ideal":
        ref = f0 + B * (t - delay) / tau
    else:
        raise ValueError("ref_line must be fit or ideal")
    residual = f - ref
    return np.max(abs(residual)) / abs(B), residual, t


def lfm_phase_diff(
    signal,
    fs,
    f0,
    B,
    tau,
    *,
    interval=1,
    edge_fraction=0.01,
    ref_line="fit",
    delay=0.0,
    extract=False,
):
    x = _vector(signal, fs)
    if extract:
        x, _, info = lfm_prepare_signal(x, fs, f0, f0 + B, tau)
        delay = info["LocalDelayTime"]
    if interval != int(interval) or interval < 1:
        raise ValueError("interval must be a positive integer")
    interval = min(int(interval), len(x) - 1)
    phase = np.unwrap(np.angle(hilbert(x - np.mean(x))))
    f = (phase[interval:] - phase[:-interval]) * fs / (2 * np.pi * interval)
    t = (np.arange(len(f)) + interval / 2) / fs
    return _linearity(t, f, f0, B, tau, edge_fraction, ref_line, delay)


def lfm_stft(
    signal,
    fs,
    f0,
    B,
    tau,
    *,
    window=None,
    nfft=None,
    noverlap=None,
    edge_fraction=0.05,
    ref_line="fit",
    delay=0.0,
    extract=False,
):
    x = _vector(signal, fs)
    if extract:
        x, _, info = lfm_prepare_signal(x, fs, f0, f0 + B, tau)
        delay = info["LocalDelayTime"]
    if window is None:
        window = np.kaiser(_power_above(max(64, len(x) // 500)), 6)
    n = len(window)
    if nfft is None:
        nfft = _power_above(max(64, len(x) // 100))
    if noverlap is None:
        noverlap = n // 2
    if not 0 <= noverlap < n or nfft < n:
        raise ValueError("invalid STFT geometry")
    starts = np.arange(0, len(x) - n + 1, n - noverlap)
    peaks = []
    for a in starts:
        mag = abs(np.fft.rfft(x[a : a + n] * window, nfft))
        i = np.argmax(mag)
        peaks.append((i + peak_offset(mag, i)) * fs / nfft)
    return _linearity(
        (starts + n / 2) / fs,
        np.asarray(peaks),
        f0,
        B,
        tau,
        edge_fraction,
        ref_line,
        delay,
    )


def nlfm_similarity(signal, fs, f0_ghz, f1_ghz, pulse_us):
    x = _vector(signal, fs)
    f0, f1, T = f0_ghz * 1e9, f1_ghz * 1e9, pulse_us * 1e-6
    B = f1 - f0
    if not np.isfinite([f0, f1, T]).all() or not (
        0 < min(f0, f1) and B != 0 and max(f0, f1) < fs / 2 and T > 0
    ):
        raise ValueError("NLFM 参考与采样率无效")
    maximum = min(8192, len(x) // 8, int(fs * T / 8))
    if len(x) < 1024 or maximum < 64:
        raise ValueError("有效样本或轨迹时间分辨率不足")
    N = floor_power(min(maximum, max(64, fs * np.sqrt(T / (2 * abs(B))))))
    st = ridge(x, fs, N, 4096, display=False)
    t, f = st["time_s"], st["frequency_hz"]
    idx = np.flatnonzero(
        st["valid_track"]
        & smooth_mask(f, fs, N, B)
        & (f >= min(f0, f1))
        & (f <= max(f0, f1))
    )
    segments = [
        j
        for j in runs(t, f, idx, B)
        if np.ptp(t[j]) >= 0.1 * T and np.ptp(f[j]) >= 0.1 * abs(B)
    ]
    if not segments:
        raise ValueError("没有足够长的扫频片段")
    chosen = max(segments, key=lambda j: np.ptp(t[j]))
    times, measured = t[chosen], f[chosen]
    origin = np.median(times / T - np.sqrt((measured - f0) / B))

    def cost(o):
        return np.mean(((measured - f0) / B - (times / T - o) ** 2) ** 2)

    origin = (
        minimize_scalar(
            cost,
            bounds=(origin - 0.1, origin + 0.1),
            method="bounded",
            options={"xatol": 1e-8},
        ).x
        * T
    )
    rel = times - origin
    inside = (rel >= 0) & (rel <= T)
    rel, measured = rel[inside], measured[inside]
    if len(rel) < 8:
        raise ValueError("对齐后有效轨迹不足")
    ref = f0 + B * (rel / T) ** 2
    r2 = rsquared(measured, ref)
    if not np.isfinite(r2):
        raise ValueError("轨迹频率变化太小")
    tc, fc = min(1, np.ptp(rel) / T), min(1, np.ptp(measured) / abs(B))
    return r2, dict(
        R2=r2,
        pulse_start_s=origin,
        time_us=rel * 1e6,
        measured_GHz=measured / 1e9,
        reference_GHz=ref / 1e9,
        rms_error_Hz=np.sqrt(np.mean((measured - ref) ** 2)),
        time_coverage=tc,
        frequency_coverage=fc,
        window_samples=N,
        nfft=4 * N,
        processed_frames=len(t),
        status="已计算，未设置验收门限"
        if min(tc, fc) >= 0.9
        else "局部轨迹结果，完整脉冲尚未验证",
    )
