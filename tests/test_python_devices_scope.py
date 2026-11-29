import io
from pathlib import Path
import socket
import struct
import sys
import tempfile
import threading
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "Host"))
from ddslab.devices import ScopeAdapter
from ddslab.devices.scpi import ieee_block, Scpi


class Scope:
    def __init__(self, model="DSOZ592A"):
        self.model = model
        self.log = []
        self.single = self.closed = self.broken = False
        self.source, self.fmt = "CHAN1", "ASCII"
        self.ready = True
        self.count = 4

    def close(self):
        self.closed = True

    def write(self, cmd):
        assert not self.closed
        self.log.append(cmd)
        if cmd.startswith(":WAVeform:SOURce "):
            self.source = cmd.split()[-1]
        if cmd.startswith(":WAVeform:FORMat "):
            self.fmt = cmd.split()[-1]
        if cmd == ":SINGle":
            self.single = True

    def query(self, cmd):
        self.log.append(cmd)
        table = {
            "*IDN?": f"Keysight,{self.model},SERIAL,1",
            ":SYSTem:ERRor?": "0,No error",
            ":CHANnel2:DISPlay?": "1",
            ":WAVeform:SOURce?": self.source,
            ":WAVeform:FORMat?": self.fmt,
            ":WAVeform:BYTeorder?": "MSBF",
            ":STOP;*OPC?": "1",
            ":ADER?": "1",
            ":AER?": str(int(self.single and self.ready)),
            "*OPC?": "1",
            ":ACQuire:SRATe?": "32e9",
            ":ACQuire:POINts?": "4",
            ":TIMebase:SCALe?": "1e-6",
            ":TRIGger:SWEep?": "TRIG",
            "*OPT?": "13GHz",
            ":ACQuire:BANDwidth?": "13e9",
            ":ACQuire:BANDwidth:FRAMe?": "11e9",
            ":CHANnel1:ISIM:BWLimit?": "1",
            ":CHANnel1:ISIM:BANDwidth?": "8e9",
            ":CHANnel1:ISIM:BWLimit:TYPE?": "WALL",
        }
        if cmd == ":WAVeform:PREamble?":
            if self.source == "CHANnel2":
                return "2,1,0"
            return ",".join(
                ["2", "1", str(self.count), "1", "0.5", "-1", "1", "0.01", "0.2", "2"]
                + ["0"] * 12
                + ["10e9", "1e3"]
            )
        if cmd.endswith("ADC:CLIPped?"):
            return "2" if cmd.startswith(":CHANnel1:") else "0"
        return table[cmd]

    def block(self, cmd, maximum):
        self.log.append(cmd)
        payload = struct.pack(">4h", -32736, 2, 3, 30720)
        if self.broken:
            raise EOFError("incomplete IEEE block")
        assert len(payload) <= maximum
        return b"#18" + payload + b"\r\n", payload


class ScopeTests(unittest.TestCase):
    def adapter(self, model="DSOZ592A", **kwargs):
        self.peer = Scope(model)
        scope = ScopeAdapter(
            "mock",
            5025,
            model,
            timeout=0.15,
            transport_factory=lambda *a: self.peer,
            **kwargs,
        )
        return scope

    def test_error_on_wrong_serial_before_capture(self):
        scope = self.adapter(serial="WRONG")
        with self.assertRaisesRegex(ValueError, "identity"):
            scope.connect()
        self.assertTrue(self.peer.closed)
        self.assertEqual(self.peer.log, ["*IDN?"])

    def test_current_record_archive_and_restore(self):
        import hdf5storage
        import numpy as np

        scope = self.adapter()
        self.assertFalse(scope.connect()["bandwidth"]["verified"])
        with tempfile.TemporaryDirectory() as folder:
            cap = scope.read_current(folder, "A", [1, 2])
            self.assertFalse(cap["completion_verified"])
            self.assertEqual(cap["capture_id"], "A")
            self.assertEqual(cap["source"], "MOCK_SCOPE_CURRENT")
            np.testing.assert_allclose(cap["time_s"], [-1.5, -1, -0.5, 0])
            np.testing.assert_allclose(
                cap["voltage_v"], (np.array([-32736, 2, 3, 30720]) - 2) * 0.01 + 0.2
            )
            md = cap["metadata"]
            self.assertEqual(md["analog_passband_hz"], [1000, 10e9])
            self.assertEqual(md["raw_word_clipped_status"], 3)
            self.assertEqual(cap["unavailable_channels"][0]["channel"], 2)
            from ddslab.analysis.storage import load_capture

            reopened = load_capture(cap["raw_file"], channel=1)
            np.testing.assert_allclose(reopened["voltage_v"], cap["voltage_v"])
            self.assertEqual(reopened["capture_id"], "A")
            archived = hdf5storage.loadmat(cap["raw_file"])
            self.assertIn("capture", archived)
            # MATLAB v7.3 reverses HDF5 dimensions. The instrument name is
            # a character row and passband is a numeric row, as in legacy records.
            import h5py

            with h5py.File(cap["raw_file"]) as h:
                self.assertEqual(h["capture/profile"].shape, (len(scope.model), 1))
                self.assertEqual(h["capture/analog_passband_hz"].shape, (2, 1))
                self.assertEqual(
                    h["capture/analog_passband_hz"].attrs["MATLAB_class"], b"double"
                )
            with self.assertRaises(FileExistsError):
                scope.read_current(folder, "B", [1])
            self.assertNotIn(":SINGle", self.peer.log)
            self.assertEqual((self.peer.source, self.peer.fmt), ("CHAN1", "ASCII"))

    def test_uxr_arm_complete_consumed_once(self):
        scope = self.adapter("UXR0134A")
        self.assertEqual(scope.connect()["bandwidth"]["effective_hz"], 8e9)
        with tempfile.TemporaryDirectory() as folder:
            with self.assertRaises(RuntimeError):
                scope.read_fresh(folder, [1])
            scope.arm("X")
            self.assertTrue(scope.is_complete())
            cap = scope.read_fresh(folder, [1])
            self.assertTrue(cap["completion_verified"])
            self.assertTrue(cap["metadata"]["clipped"])
            self.assertEqual(cap["metadata"]["adc_clipped_status"], [2, 0, 0, 0])
            with self.assertRaises(RuntimeError):
                scope.read_fresh(folder, [1])
            a = self.peer.log
            i = a.index(":SINGle")
            self.assertIn(":ACQuire:ADC:CLIPped:CLEar", a[:i])
            self.assertEqual(
                a[i + 1 : i + 5], [":AER?", ":SYSTem:ERRor?", ":ADER?", "*OPC?"]
            )

    def test_apply_uses_quantized_settings_and_verifies_channel_readback(self):
        scope = self.adapter()
        scope.connect()
        values = {
            ":TIMebase:SCALe?": "2e-6",
            ":TIMebase:POSition?": "0",
            ":ACQuire:MODE?": "RTIM",
            ":ACQuire:POINts:AUTO?": "1",
            ":TRIGger:EDGE:SOURce?": "AUX",
            ":TRIGger:MODE?": "EDGE",
            ":TRIGger:EDGE:SLOPe?": "POS",
            ":TRIGger:LEVel? AUX": ".1",
        }
        for i in (1, 2):
            for key, value in {
                "DISPlay?": "1",
                "SCALe?": ".5",
                "OFFSet?": "0",
                "INPut?": "DCFIFTY",
            }.items():
                values[f":CHANnel{i}:{key}"] = value
        query = self.peer.query
        self.peer.query = lambda cmd: values[cmd] if cmd in values else query(cmd)
        out = scope.apply(
            dict(
                timebase_scale_s=2.1e-6,
                channels=[dict(channel=2, scale_v=0.5, coupling="DC50")],
            )
        )
        self.assertEqual(out["timebase_scale_s"], 2e-6)
        self.assertEqual(out["channels"][1]["coupling"], "DC50")
        self.assertEqual(out["trigger"]["source"], "AUX")
        values[":CHANnel2:SCALe?"] = ".7"
        with self.assertRaisesRegex(ValueError, "requested"):
            scope.apply(dict(channels=[dict(channel=2, scale_v=0.5)]))
        self.assertFalse(scope.connected)

    def test_single_requires_full_new_completion(self):
        scope = self.adapter()
        scope.connect()
        self.assertFalse(scope.single()["external_trigger_verified"])
        self.assertIn(":SINGle", self.peer.log)
        self.assertFalse(scope.armed)

    def test_failed_arm_stops_and_rejects_fresh(self):
        scope = self.adapter()
        scope.connect()
        self.peer.ready = False
        with self.assertRaises(TimeoutError):
            scope.arm("X")
        self.assertIn(":STOP", self.peer.log)
        self.assertFalse(scope.armed)

    def test_retire_on_incomplete_binary(self):
        scope = self.adapter()
        scope.connect()
        self.peer.broken = True
        with tempfile.TemporaryDirectory() as folder, self.assertRaises(EOFError):
            scope.read_current(folder, "A", [1])
        self.assertTrue(self.peer.closed)
        self.assertFalse(scope.connected)
        self.assertEqual(self.peer.log[-1], ":WAVeform:DATA?")

    def test_explicit_uxr_profile_can_disable_queries(self):
        scope = self.adapter(
            "UXR0134A",
            profile=dict(
                scope_clip_query=False,
                scope_bandwidth_query=False,
                scope_nominal_bandwidth_hz=10e9,
            ),
        )
        self.assertEqual(scope.connect()["bandwidth"]["effective_hz"], 10e9)
        scope.arm("X")
        self.assertNotIn("*OPT?", self.peer.log)
        self.assertNotIn(":ACQuire:ADC:CLIPped:CLEar", self.peer.log)

    def test_dsoz_rate_and_coupling_before_writes(self):
        scope = self.adapter()
        scope.connect()
        original = self.peer.log.copy()
        with self.assertRaises(ValueError):
            scope.apply(
                {
                    "sample_rate_hz": 160e9,
                    "acquire_points": 128,
                    "raw_acquisition": True,
                }
            )
        with self.assertRaises(ValueError):
            scope.apply({"channels": [{"channel": 1, "coupling": "AC"}]})
        self.assertEqual(self.peer.log, original)
        commands = scope.validate_settings(
            {
                "sample_rate_hz": 160e9,
                "acquire_points": "AUTO",
                "raw_acquisition": True,
                "channels": [
                    {"channel": 1, "display": True},
                    {"channel": 2, "display": False},
                ],
            }
        )
        self.assertIn((":ACQuire:POINts:AUTO 1", ":ACQuire:POINts:AUTO?", 1), commands)

    def test_block_size_digits_and_terminator(self):
        for invalid in (b"#0", b"#210", b"#x", b"#1z", b"#12ab!", b"#22"):
            with self.subTest(data=invalid), self.assertRaises(ValueError):
                ieee_block(io.BytesIO(invalid).read, 5)
        self.assertEqual(ieee_block(io.BytesIO(b"#13abc\r\n").read, 3)[1], b"abc")

    def test_block_transport_fragmented_with_embedded_newline(self):
        left, right = socket.socketpair()
        self.addCleanup(left.close)
        self.addCleanup(right.close)
        transport = Scpi.__new__(Scpi)
        transport.sock, transport.timeout = left, 1

        def peer():
            self.assertEqual(right.recv(4096), b"DATA?\n")
            for part in [b"#", b"1", b"3", b"z\n", b"x\r", b"\n"]:
                right.sendall(part)

        thread = threading.Thread(target=peer)
        thread.start()
        try:
            self.assertEqual(transport.block("DATA?", 3)[1], b"z\nx")
        finally:
            thread.join()
