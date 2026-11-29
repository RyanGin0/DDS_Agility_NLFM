import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Host"))
from ddslab.analysis import (
    analyze,
    integrity,
    load_capture,
    CaptureStore,
    nlfm_similarity,
    hop_triggers,
    measurement_config,
    plot_capture,
    plot_result,
    plot_stft,
)


def sweep(mode):
    fs = 8e9
    t = np.arange(-16000, 80000) / fs
    T = 6e-6
    cfg = dict(
        mode=mode,
        f0_hz=800e6,
        f1_hz=1600e6,
        pulse_s=T,
        pri_s=18e-6,
        scope_reference_plane="direct_dac",
        measurement_reference_verified=True,
        scope_trigger_source="CHANNEL",
        scope_trigger_channel=2,
        scope_trigger_slope="NEGative",
        scope_capture_ch2=True,
        scope_signal_channel=1,
        scope_monitor_channel=2,
        scope_level_v=-0.03,
        nlfm_model="quadratic",
    )
    d = 1 + (mode == "NLFM")
    active = (t >= 0) & (t < T)
    y = (
        np.cos(2 * np.pi * (800e6 * t + 800e6 * T * (t / T) ** (d + 1) / (d + 1)))
        * active
    )
    pulse = lambda delay: np.exp(-np.maximum(t - delay, 0) / 0.25e-6) * (t >= delay)
    marker = dict(
        channel=2,
        time_s=t,
        voltage_v=0.06 * (pulse(T) - pulse(0)),
        axis_interval_s=1 / fs,
    )
    md = dict(
        channels=[dict(channel=1), marker],
        clipped=False,
        adc_clipped_status=[0] * 4,
        analog_bandwidth_hz=3e9,
        bandwidth_verified=True,
        capture_id="paired",
        completion_verified=True,
    )
    cap = dict(
        time_s=t,
        voltage_v=y,
        sample_rate_hz=fs,
        metadata=md,
        signal_channel=1,
        source="REAL_SCOPE",
        completion_verified=True,
        capture_id="paired",
        config=cfg,
    )
    return cap, cfg


class AnalysisTests(unittest.TestCase):
    def test_experiment_matlab_types(self):
        import h5py
        from ddslab.planning import defaults, compile_plan

        root = Path(__file__).resolve().parents[1] / "Host"
        cfg = defaults(root)
        cfg.update(
            mode="CW",
            frequency_input="DAC",
            f0_hz=900e6,
            f1_hz=900e6,
            pulse_s=6e-6,
            pri_s=18e-6,
            compensation_enabled=False,
            stitch_enabled=False,
            lfm_custom_channels=False,
        )
        capture, _ = sweep("CW")
        capture.update(compiled=compile_plan(cfg, root), config=cfg)
        with TemporaryDirectory() as folder:
            CaptureStore().save(folder, {}, capture, {"status": "已计算"}, [])
            path = Path(folder) / "experiment.mat"
            with h5py.File(path) as mat:
                # MATLAB v7.3 stores array dimensions in reversed order in HDF5.
                self.assertEqual(
                    mat["capture/capture_id"].shape, (len(capture["capture_id"]), 1)
                )
                self.assertEqual(mat["analysis/status"].shape, (3, 1))
                self.assertEqual(
                    mat["capture/voltage_v"].shape, (1, len(capture["voltage_v"]))
                )
                table = mat["capture/config/compensation_channels"]
                self.assertEqual(table.attrs["MATLAB_class"], b"cell")
                self.assertEqual(table.shape, (11, 2))
                self.assertEqual(mat[table[0, 0]].attrs["MATLAB_class"], b"char")
                self.assertNotIn(
                    mat[table[1, 0]].attrs["MATLAB_class"], (b"char", b"logical")
                )
                self.assertEqual(mat[table[10, 0]].attrs["MATLAB_class"], b"logical")
                for key in ("cfg/ch", "report/profiles"):
                    self.assertEqual(
                        mat["capture/compiled/" + key].attrs["MATLAB_class"], b"struct"
                    )
            restored = load_capture(path)
            self.assertEqual(restored["capture_id"], capture["capture_id"])
            self.assertEqual(len(restored["config"]["compensation_channels"][0]), 11)
            self.assertEqual(len(restored["compiled"]["cfg"]["ch"]), 2)

    def test_sweep_metrics(self):
        for mode in ("LFM", "NLFM"):
            cap, cfg = sweep(mode)
            r = analyze(cap, cfg)
            self.assertTrue(r["valid"], r)
            self.assertFalse(r["quality_pass"])
            if mode == "LFM":
                self.assertLess(r["metrics"]["linearity_max_over_bandwidth"], 0.002)
            else:
                self.assertGreater(r["metrics"]["ideal_R2"], 0.999)
                r2, info = nlfm_similarity(cap["voltage_v"], 8e9, 0.8, 1.6, 6)
                self.assertGreater(r2, 0.999)
                self.assertAlmostEqual(info["pulse_start_s"] * 1e6, 2, delta=0.02)

    def test_paired_evidence(self):
        cap, cfg = sweep("LFM")
        noise = np.random.default_rng(17).normal(0, 0.006, len(cap["voltage_v"]))
        cap["voltage_v"] = noise + 0.014 * cap["voltage_v"]
        self.assertTrue(integrity(cap, cfg)["complete"])
        cap["metadata"]["capture_id"] = "stale"
        self.assertFalse(integrity(cap, cfg)["complete"])

    def test_preserve_and_read(self):
        cap, cfg = sweep("CW")
        with TemporaryDirectory() as root:
            store = CaptureStore()
            folder, _ = store.new_folder(root, "original", "CW")
            store.save(folder, {"mock": False}, cap, {}, ["done"])
            np.testing.assert_array_equal(
                load_capture(folder / "experiment.mat")["voltage_v"], cap["voltage_v"]
            )
            with self.assertRaises(ValueError):
                CaptureStore(mock=True).new_folder(root, "original", "CW")
            _, archive = store.new_folder(root, "original", "CW")
            self.assertTrue((archive / "experiment.mat").exists())

    def test_matlab_numeric_reference(self):
        # radarlab.analyze on f624e1f with MATLAB R2026b, same deterministic record.
        T, fs = 64e-6, 64e6
        t = np.arange(-512, 5120) / fs
        for mode, key, expected in (
            ("CW", "sfdr_db", 39.99997845642114),
            ("LFM", "linearity_max_over_bandwidth", 8.616884116493166e-5),
            ("NLFM", "ideal_R2", 0.9999994319472124),
        ):
            d = 1 + (mode == "NLFM")
            B = 0 if mode == "CW" else 10e6
            y = (
                np.cos(2 * np.pi * (4e6 * t + B * T * (t / T) ** (d + 1) / (d + 1)))
                + 0.01 * np.cos(2 * np.pi * 8.5e6 * t)
            ) * ((t >= 0) & (t < T))
            c = dict(
                time_s=t,
                voltage_v=y,
                sample_rate_hz=fs,
                capture_id="oracle",
                source="OFFLINE",
                metadata=dict(
                    clipped=False, analog_bandwidth_hz=20e6, bandwidth_verified=True
                ),
            )
            q = dict(
                mode=mode,
                f0_hz=4e6,
                f1_hz=14e6,
                pulse_s=T,
                pulse_start_s=0.0,
                measurement_reference_verified=True,
                nlfm_model="quadratic",
            )
            r = analyze(c, q)
            self.assertTrue(r["valid"])
            np.testing.assert_allclose(
                r["metrics"][key], expected, rtol=1e-8, atol=2e-12
            )
            self.assertGreater(len(plot_result(r).axes[0].lines), 0)
            self.assertGreater(len(plot_capture(c).axes[0].lines), 0)
            if mode != "CW":
                self.assertEqual(len(plot_stft(r).axes), 2)

    def test_hop_trigger_evidence_and_missing_edge(self):
        N, step = 26700, 100
        t = (np.arange(N) - 27) * 1e-8
        marker = dict(
            channel=2,
            time_s=t,
            voltage_v=np.where(np.arange(N) % step < 10, -1.0, 0.0),
            axis_interval_s=1e-8,
        )
        c = dict(metadata={"channels": [marker]})
        q = dict(
            mode="HOP",
            dwell_s=1e-6,
            scope_monitor_channel=2,
            scope_trigger_channel=2,
            scope_capture_ch2=True,
            analysis_limits={"chunk_samples": 128, "max_hop_edges": 257},
        )
        cfg = hop_triggers(c, q)
        self.assertTrue(cfg["hop_trigger_evidence"]["edges_limited"])
        np.testing.assert_allclose(
            np.diff(cfg["hop_trigger_times_s"]), 1e-6, rtol=1e-12
        )
        marker["voltage_v"][step : 2 * step] = 0
        self.assertNotIn("hop_trigger_times_s", hop_triggers(c, cfg))

    def test_null_dwell_recovers_period_from_measured_edges(self):
        count, step = 26700, 100
        n = np.arange(count)
        t = (n - 125) * 1e-8
        marker = dict(
            channel=2,
            time_s=t,
            voltage_v=np.where(n % step < 10, -1.0, 0.0),
            axis_interval_s=1e-8,
        )
        cfg = dict(
            mode="HOP",
            dwell_s=None,
            scope_monitor_channel=2,
            scope_trigger_channel=2,
            scope_capture_ch2=True,
        )
        q = hop_triggers(dict(metadata={"channels": [marker]}), cfg)
        self.assertAlmostEqual(q["dwell_s"], 1e-6)
        self.assertEqual(
            q["hop_trigger_evidence"]["period_source"], "measured_monitor_edges"
        )
        self.assertEqual(len(q["hop_trigger_times_s"]), 257)

    def test_null_measurement_evidence_is_unknown(self):
        cap, cfg = sweep("LFM")
        cap["metadata"].update(
            adc_min_v=None,
            adc_max_v=None,
            analog_passband_hz=None,
            analog_bandwidth_hz=None,
            clipped=None,
        )
        result = integrity(cap, cfg)
        self.assertTrue(result["valid"])
        self.assertTrue(result["measurement_limited"])
        self.assertEqual(result["evidence"]["clipping"], "unknown")
        self.assertEqual(result["evidence"]["analog_bandwidth"], "unknown")

    def test_complete_hop_against_matlab(self):
        fs = 64e6
        n = np.arange(256 * 260)
        t = (n - 16) / fs
        f = np.array([4e6, 10e6])
        hz = f[(n // 256) % 2]
        cfg = dict(
            mode="HOP",
            f0_hz=f[0],
            f1_hz=f[1],
            pulse_s=1e-6,
            frequencies_hz=np.tile(f, 128),
            dwell_s=256 / fs,
            scope_monitor_channel=2,
            scope_trigger_channel=2,
            scope_capture_ch2=True,
            measurement_reference_verified=True,
        )
        marker = dict(
            channel=2,
            time_s=t,
            axis_interval_s=1 / fs,
            voltage_v=-(n % 256 < 20).astype(float),
        )
        c = dict(
            time_s=t,
            voltage_v=np.cos(np.cumsum(2 * np.pi * hz / fs)),
            sample_rate_hz=fs,
            capture_id="oracle",
            source="OFFLINE",
            metadata=dict(
                clipped=False,
                analog_bandwidth_hz=20e6,
                bandwidth_verified=True,
                channels=[marker],
            ),
        )
        m = analyze(c, cfg)["metrics"]
        self.assertEqual(m["detected_entries"], 256)
        self.assertTrue(m["order_consistent_at_resolution"])
        np.testing.assert_allclose(
            m["frequency_rms_error_hz"], 26462.617180697445, rtol=1e-8
        )

    def test_no_binding_for_existing_record(self):
        c, q = sweep("LFM")
        unbound = measurement_config(q, None)
        self.assertFalse(unbound["measurement_reference_verified"])
        c["metadata"]["acquisition_origin"] = "existing_scope_record"
        r = analyze(c, unbound)
        self.assertTrue(r["valid"], r["warnings"])
        self.assertEqual(r["status"], "仅局部数据")
        self.assertNotIn("ideal_hz", r)
