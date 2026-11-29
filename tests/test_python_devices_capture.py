"""One GUI acquisition through the real controller, compiler and both device adapters.

All I/O terminates at in-process DPD1 / SCPI peers. Four synthetic ADC codes
exercise receipt and archive handling without qualifying as a measured RF pulse.
"""

import json
from pathlib import Path
import shutil
import struct
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "Host"))
from ddslab.analysis.storage import load_capture
from ddslab.config import Configuration
from ddslab.devices import FpgaAdapter, ScopeAdapter
from ddslab.devices.wire import frame
from ddslab.session import Session
from test_python_devices_lifecycle import Peer
from test_python_devices_scope import Scope


class AcquisitionScope(Scope):
    def __init__(self, events):
        super().__init__()
        self.events = events
        self.settings = {}
        self.on_arm = None
        self.completion_error = False

    def write(self, cmd):
        super().write(cmd)
        self.events.append(cmd)
        if cmd == ":SINGle" and self.on_arm:
            self.on_arm()
        if " " not in cmd:
            return
        path, value = cmd.split(" ", 1)
        if path == ":TRIGger:LEVel":
            source, value = value.split(",")
            path = path + "? " + source
        else:
            path += "?"
        if path == ":ACQuire:SRATe?":
            value = "25.6e9"  # actual supported step
        self.settings[path] = value

    def query(self, cmd):
        self.events.append(cmd)
        if cmd == ":ADER?" and self.single and self.completion_error:
            raise EOFError("simulated loss of the acquisition completion reply")
        if cmd == ":WAVeform:BYTeorder?":
            return "LSBF"
        return self.settings[cmd] if cmd in self.settings else super().query(cmd)

    def block(self, cmd, maximum):
        self.events.append(cmd)
        data = struct.pack("<4h", -32736, 2, 3, 30720)
        if len(data) > maximum:
            raise ValueError("requested block is smaller than the record")
        return b"#18" + data + b"\n", data


class CaptureChainTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        shutil.copy(ROOT / "Host/paths.json", self.root)
        shutil.copytree(ROOT / "Host/app/config", self.root / "app/config")
        config = Configuration(self.root)
        self.events = []
        self.ps = Peer()
        self.scope = AcquisitionScope(self.events)

        def exchange(packet):
            self.events.append(
                {0x14: "FPGA_START", 0x17: "FPGA_STOP", 0x16: "FPGA_STATUS"}.get(
                    packet[6], packet[6]
                )
            )
            ack = self.ps.exchange(packet)
            if packet[6] == 1:
                words = bytearray(ack[32:])
                struct.pack_into("<I", words, 28, int(config.selection[1], 0))
                return frame(0x81, 1, words)
            return ack

        def fpga_factory(*args, **kwargs):
            return FpgaAdapter(*args, exchange=exchange, **kwargs)

        def scope_factory(*args, **kwargs):
            return ScopeAdapter(
                *args, transport_factory=lambda *_: self.scope, **kwargs
            )

        self.s = Session(config, fpga_factory=fpga_factory, scope_factory=scope_factory)
        self.s.edit(
            dict(
                self.s.config,
                mode="CW",
                frequency_input="DAC",
                pulse_s=1e-6,
                pri_s=10e-6,
                f0_hz=100e6,
                f1_hz=100e6,
                scope_capture_ch2=False,
                scope_trigger_source="AUX",
                compensation_enabled=False,
                lfm_custom_channels=False,
                stitch_enabled=False,
            )
        )
        self.s.connect_all()
        self.s.preview()
        self.s.preload()
        self.events.clear()

    def transaction(self):
        record = json.loads(
            (self.s.folder / "transaction.json").read_text(encoding="utf-8")
        )
        self.assertTrue(record["mock"])
        self.assertEqual(record["persistence_state"], "complete")
        self.assertTrue(self.s.folder.is_relative_to(self.root))
        return record

    def assert_events(self, expected):
        start = 0
        for event in expected:
            start = self.events.index(event, start) + 1

    def test_single_start_complete_stop_download_and_archive(self):
        raw = self.s.acquire("offline", with_output=True)
        self.assert_events(
            [
                ":SINGle",
                ":AER?",
                "FPGA_START",
                ":ADER?",
                "*OPC?",
                "FPGA_STOP",
                "FPGA_STATUS",
                ":WAVeform:DATA?",
            ]
        )
        self.assertEqual(self.events.count("FPGA_START"), 1)
        self.assertEqual(self.events.count("FPGA_STOP"), 1)
        self.assertFalse(self.ps.running)
        self.assertEqual(self.s.output, "STOPPED")
        self.assertTrue(raw["completion_verified"])
        self.assertFalse(raw["hardware_receipt"]["fpga"]["status"]["hardware_running"])
        self.assertEqual(raw["source"], "MOCK_SCOPE")
        self.assertEqual(raw["config"]["scope_sample_rate_hz"], 25.6e9)
        self.assertEqual(
            raw["hardware_receipt"]["scope_settings"]["sample_rate_hz"], 25.6e9
        )
        receipt = self.transaction()
        self.assertIn(receipt["state"], {"PARTIAL", "FAILED"})
        self.assertEqual(receipt["config"]["scope_sample_rate_hz"], 25.6e9)
        self.assertEqual(raw["capture_id"], receipt["capture_id"])
        for filename in ("raw_scope.mat", "experiment.mat"):
            with self.subTest(filename):
                saved = load_capture(self.s.folder / filename)
                self.assertEqual(saved["capture_id"], receipt["capture_id"])
                self.assertEqual(len(saved["voltage_v"]), 4)

    def test_firmware_changed_after_single_before_start(self):
        def switch():
            path = self.s.settings.paths["capabilities_file"]
            doc = json.loads(path.read_text(encoding="utf-8"))
            doc["selected_firmware"] = "legacy_qspi"
            path.write_text(json.dumps(doc), encoding="utf-8")

        self.scope.on_arm = switch
        with self.assertRaisesRegex(ValueError, "固件"):
            self.s.acquire("changed", with_output=True)
        self.assert_events([":SINGle", ":AER?", "FPGA_STOP", "FPGA_STATUS"])
        self.assertNotIn("FPGA_START", self.events)
        self.assertNotIn(":WAVeform:DATA?", self.events)
        self.assertEqual(self.transaction()["state"], "FAILED")
        self.assertFalse(self.ps.running)
        self.assertEqual(self.s.output, "STOPPED")

    def test_completion_transport_loss_stops_and_reads_back(self):
        self.scope.completion_error = True
        with self.assertRaisesRegex(EOFError, "completion"):
            self.s.acquire("lost", with_output=True)
        self.assert_events(
            [":SINGle", "FPGA_START", ":ADER?", "FPGA_STOP", "FPGA_STATUS"]
        )
        self.assertEqual(self.events.count("FPGA_START"), 1)
        self.assertNotIn(":WAVeform:DATA?", self.events)
        self.assertEqual(self.s.output, "STOPPED")
        self.assertFalse(self.ps.running)
        self.assertFalse(self.s.receipts["fpga"]["status"]["hardware_running"])
        self.assertIsNone(self.s.scope)
        self.assertEqual(self.transaction()["state"], "FAILED")
        self.assertFalse((self.s.folder / "raw_scope.mat").exists())
