import numpy as np
from matplotlib.figure import Figure


def _axes(figure):
    if figure is None:
        figure = Figure()
    figure.clear()
    return figure, figure.add_subplot(111)


def plot_capture(capture, figure=None):
    figure, ax = _axes(figure)
    t = np.asarray(capture["time_s"])
    y = np.asarray(capture["voltage_v"])
    step = max(1, int(np.ceil(len(t) / 12000)))
    indices = []
    for a in range(0, len(y), step):
        block = y[a : a + step]
        indices.extend(sorted([a + block.argmin(), a + block.argmax()]))
    ax.plot(t[indices] * 1e6, y[indices])
    ax.set(
        xlabel="Time (µs)",
        ylabel="Voltage (V)",
        title=f"{capture.get('source', '')} / {capture.get('capture_id', '')}",
    )
    return figure


def plot_stft(result, figure=None):
    figure, ax = _axes(figure)
    t = np.asarray(result.get("stft_time_s", result["time_s"]))
    f = np.asarray(result["stft_frequency_hz"])
    z = np.asarray(result["stft_db"], float)
    if not np.isfinite(z).any():
        raise ValueError("时频图没有有效幅度数据")
    z = z - np.nanmax(z[np.isfinite(z)])
    mesh = ax.pcolormesh(
        (t - t.min()) * 1e6, f / 1e9, z, shading="auto", vmin=-25, vmax=0
    )
    ax.set(xlabel="Relative time (µs)", ylabel="Frequency (GHz)")
    figure.colorbar(mesh, ax=ax, label="Normalized magnitude (dB)")
    return figure


def plot_result(result, figure=None):
    figure, ax = _axes(figure)
    if "spectrum_frequency_hz" in result:
        ax.plot(result["spectrum_frequency_hz"] / 1e9, result["spectrum_db"])
        ax.set(xlabel="Frequency (GHz)", ylabel="Power (dBc)")
        if "analysis_band_hz" in result["parameters"]:
            ax.set_xlim(np.array(result["parameters"]["analysis_band_hz"]) / 1e9)
    elif "time_s" in result:
        t = np.asarray(result["time_s"]) * 1e6
        for k, ls, label in (
            ("frequency_hz", "-", "Measured"),
            ("ideal_hz", "--", "Reference"),
            ("fit_hz", ":", "Fit"),
        ):
            if k in result:
                ax.plot(t, np.asarray(result[k]) / 1e9, ls, label=label)
        ax.set(xlabel="Time (µs)", ylabel="Frequency (GHz)")
        ax.legend()
    return figure


def quality_rows(result):
    m = result.get("metrics", {})
    mode = result["config"]["mode"]
    if mode == "LFM":
        val = m.get(
            "linearity_max_over_bandwidth", m.get("worst_linearity_max_over_bandwidth")
        )
        return [("LFM 线性度", f"{val:.3e}" if val is not None else result["status"])]
    if mode == "NLFM":
        val = m.get("ideal_R2")
        return [
            (
                "NLFM 相似度 R²",
                np.format_float_positional(
                    val, unique=False, precision=17, fractional=False
                )
                if val is not None
                else result["status"],
            )
        ]
    rows = []
    for k, v in m.items():
        if k.endswith("_hz"):
            k = k[:-3] + "_GHz"
            v = np.asarray(v) / 1e9
        rows.append(
            (
                k,
                np.array2string(
                    np.asarray(v), formatter={"float_kind": lambda a: f"{a:.3e}"}
                ),
            )
        )
    return rows
