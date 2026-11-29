"""Operator-level Tk regressions. In Linux CI run under Xvfb.

Only a temporary deployment is writable. No VISA, TCP or board is used.
"""

import json
from pathlib import Path
import shutil
import sys
from tempfile import TemporaryDirectory
import time
import tkinter as tk
from tkinter import ttk
from unittest import TestCase
from unittest.mock import patch

import numpy as np

HOST = Path(__file__).resolve().parents[1] / "Host"
sys.path.insert(0, str(HOST))
from ddslab.config import Configuration
from ddslab.gui import LabWindow
from ddslab.session import Session


class OfflineScope:
    def __init__(self, *args, **kwargs):
        self.connected = False

    def connect(self):
        self.connected = True
        return {"identity": "offline scope fixture"}

    def disconnect(self):
        self.connected = False

    def read_current(self, folder, ident, channels):
        fs, pulse = 64e6, 64e-6
        t = np.arange(-512, 5120) / fs
        phase = 2 * np.pi * (4e6 * t + 0.5 * 10e6 * t**2 / pulse)
        return dict(
            time_s=t,
            voltage_v=np.cos(phase) * ((t >= 0) & (t < pulse)),
            sample_rate_hz=fs,
            capture_id=ident,
            signal_channel=channels[0],
            source="MOCK_SCOPE_CURRENT",
            completion_verified=False,
            download_verified=True,
            metadata=dict(
                clipped=False, analog_bandwidth_hz=20e6, bandwidth_verified=True
            ),
        )


def descendants(parent):
    for child in parent.winfo_children():
        yield child
        yield from descendants(child)


class GuiTests(TestCase):
    def setUp(self):
        self.temp = TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        shutil.copy(HOST / "paths.json", self.root)
        manifest = json.loads((self.root / "paths.json").read_text(encoding="utf-8"))
        manifest["paths"]["models_dir"] = str(HOST / manifest["paths"]["models_dir"])
        (self.root / "paths.json").write_text(json.dumps(manifest), encoding="utf-8")
        shutil.copytree(HOST / "app/config", self.root / "app/config")
        self.config = Configuration(self.root)
        self.session = Session(self.config, scope_factory=OfflineScope)
        if sys.platform.startswith("linux"):
            import os

            if not os.environ.get("DISPLAY"):
                self.skipTest(
                    "Tk display unavailable; run the GUI tests under xvfb-run"
                )
        self.window = tk.Tk()
        self.addCleanup(self.destroy)
        self.errors = []
        showerror = patch(
            "ddslab.gui.messagebox.showerror",
            side_effect=lambda title, msg, **kwargs: self.errors.append(str(msg)),
        )
        showerror.start()
        self.addCleanup(showerror.stop)
        network = patch(
            "socket.create_connection",
            side_effect=AssertionError("unexpected network access in offline GUI"),
        )
        self.network = network.start()
        self.addCleanup(network.stop)
        self.app = LabWindow(self.window, self.session)
        self.window.update()

    def destroy(self):
        if self.window.winfo_exists():
            if getattr(self, "app", None):
                self.app.alive = False
                self.window.after_cancel(self.app.after_id)
            self.window.destroy()

    def press(self, name):
        self.assertFalse(self.app.buttons[name].instate(["disabled"]), name)
        self.app.buttons[name].invoke()
        deadline = time.monotonic() + 20
        while self.app.pending and time.monotonic() < deadline:
            self.window.update()
            time.sleep(0.01)
        self.window.update()
        self.assertFalse(self.app.pending, name)
        self.assertFalse(self.errors, self.errors)
        self.assertNotIn("失败 ·", self.app.log.get("1.0", "end"))

    def mode(self, mode):
        self.app.params.select(0)
        self.window.update()
        self.app.mode_widget.set(mode)
        self.app.mode_widget.event_generate("<<ComboboxSelected>>")
        self.window.update()
        self.assertEqual(self.app.vars["mode"].get(), mode)

    def test_offline_preview_and_mode_callbacks(self):
        self.assertIsNone(self.session.fpga)
        self.assertIsNone(self.session.scope)
        self.assertFalse(self.app.buttons["stop"].instate(["disabled"]))
        for mode in ("CW", "LFM", "NLFM", "LFM", "CW", "NLFM"):
            self.mode(mode)
            for field, value in dict(
                frequency_input="RF", f0_hz=9.35, f1_hz=10.15, pulse_s=6, pri_s=18
            ).items():
                self.app.vars[field].set(value)
            self.press("preview")
            self.assertEqual(self.session.bundle["mode"], mode)
            self.assertFalse(self.app.buttons["preview"].instate(["disabled"]))
            self.assertIsNone(self.session.fpga)
            self.assertIsNone(self.session.scope)
        selector = next(
            w
            for w in descendants(self.window)
            if isinstance(w, ttk.Combobox)
            and str(w.cget("textvariable")) == str(self.app.view)
        )
        for name, axis in (
            ("时域", "Time"),
            ("频谱", "Frequency"),
            ("频率轨迹", "Time"),
        ):
            selector.set(name)
            selector.event_generate("<<ComboboxSelected>>")
            self.window.update()
            plot = self.app.figure.axes[0]
            self.assertTrue(plot.get_xlabel().startswith(axis))
            self.assertGreater(len(plot.lines[0].get_ydata()), 0)
        self.network.assert_not_called()

    def test_capture_analysis_and_png_via_buttons(self):
        self.mode("LFM")
        for field, value in dict(
            frequency_input="DAC", f0_hz=0.004, f1_hz=0.014, pulse_s=64, pri_s=128
        ).items():
            self.app.vars[field].set(value)
        self.app.name.set("fixture")
        self.press("scope")
        self.press("current")
        self.assertEqual(
            self.session.capture["acquisition_origin"], "existing_scope_record"
        )
        self.assertFalse(
            self.session.capture["measurement_config"]["measurement_reference_verified"]
        )
        self.press("analyze_save")
        self.assertTrue(
            self.session.analysis["valid"], self.session.analysis["warnings"]
        )
        self.assertFalse(self.session.analysis["quality_pass"])
        self.assertIsNone(self.session.fpga)
        self.assertEqual(self.session.folder.parent, self.config.paths["data_dir"])
        for filename in ("capture.png", "analysis.png", "stft.png"):
            self.assertEqual(
                (self.session.folder / filename).read_bytes()[:8], b"\x89PNG\r\n\x1a\n"
            )
        meta = json.loads(
            (self.session.folder / "analysis.json").read_text(encoding="utf-8")
        )
        self.assertEqual(meta["capture_id"], self.session.capture["capture_id"])
        self.press("plot_stft")
        self.assertGreaterEqual(len(self.app.analysis_figure.axes), 2)
        self.network.assert_not_called()

    def test_compensation_and_hop_tab_callbacks(self):
        self.app.params.select(1)
        self.window.update()
        self.assertTrue(self.app.read()["compensation_enabled"])
        self.press("preview")
        self.assertTrue(self.session.bundle["compensation_enabled"])
        self.app.params.select(2)
        self.window.update()
        self.assertEqual(self.app.read()["mode"], "HOP")
        self.press("regen")
        self.press("preview")
        self.assertEqual(len(self.session.bundle["quantized_frequency_hz"]), 256)
        self.assertEqual(len(self.session.bundle["preview_voltage_v"]), 0)
        self.network.assert_not_called()

    def test_fixed_main_canvas_and_instrument_editor(self):
        self.assertEqual(tuple(map(int, self.window.resizable())), (0, 0))
        self.assertLessEqual(self.window.winfo_width(), 1440)
        self.assertLessEqual(self.window.winfo_height(), 760)
        canvases = [w for w in descendants(self.window) if isinstance(w, tk.Canvas)]
        self.assertTrue(
            any(str(w.cget("scrollregion")) == "0 0 1440 760" for w in canvases)
        )
        self.press("instruments")
        child = next(
            w for w in self.window.winfo_children() if isinstance(w, tk.Toplevel)
        )
        self.assertEqual(tuple(map(int, child.resizable())), (0, 0))
        self.assertEqual(str(child.transient()), str(self.window))
        self.assertIs(child.grab_current(), child)
        self.assertLessEqual(child.winfo_width(), 1040)
        self.assertLessEqual(child.winfo_height(), 700)

    def test_scope_preset_changes_controls_and_persists(self):
        selector = next(
            w
            for w in descendants(self.window)
            if isinstance(w, ttk.Combobox)
            and str(w.cget("textvariable")) == str(self.app.scope_choice)
        )
        for model, channels in (("UXR0134A", 4), ("DSOZ592A", 2)):
            selector.set(model)
            selector.event_generate("<<ComboboxSelected>>")
            self.window.update()
            self.assertFalse(self.errors)
            self.assertEqual(self.session.config["scope_model"], model)
            self.assertEqual(self.session.config["scope_channel_count"], channels)
            self.assertEqual(
                Configuration(self.root).experiment()["scope_model"], model
            )
        self.assertIsNone(self.session.scope)
        self.network.assert_not_called()
