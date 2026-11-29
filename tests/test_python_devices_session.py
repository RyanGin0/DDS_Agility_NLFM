"""Controller -> native Python adapter -> byte-level peer, mirroring deployed operator sequences."""

from pathlib import Path
import sys
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "Host"))
from ddslab.config import Configuration
from ddslab.devices import FpgaAdapter, UnknownOutcome
from ddslab.planning import regenerate_hop
from ddslab.session import Session
from test_python_devices_lifecycle import Peer


class SessionWireTests(unittest.TestCase):
    def setUp(self):
        self.peer = Peer()
        settings = Configuration(ROOT / "Host")
        expected = int(settings.selection[1], 0)

        def gateway(*args, **kwargs):
            def exchange(packet):
                from ddslab.devices.wire import frame
                import struct

                ack = self.peer.exchange(packet)
                if ack[6] == 0x81:
                    raw = bytearray(ack[32:])
                    struct.pack_into("<I", raw, 28, expected)
                    return frame(0x81, 1, raw)
                return ack

            return FpgaAdapter(*args, exchange=exchange, **kwargs)

        self.s = Session(settings, fpga_factory=gateway)
        self.s.edit(
            dict(
                self.s.config,
                mode="CW",
                frequency_input="DAC",
                pulse_s=1e-6,
                pri_s=10e-6,
                f0_hz=100e6,
                f1_hz=100e6,
                compensation_enabled=False,
                lfm_custom_channels=False,
                stitch_enabled=False,
            )
        )
        self.s.connect_fpga()
        self.s.preview()
        self.s.preload()

    def hop(self):
        c = dict(
            self.s.config,
            mode="HOP",
            hop_mode="sequence",
            hop_custom_table=True,
            hop_custom_hz=[7e9, 9e9],
            codes=[1, 2],
        )
        self.s.edit(regenerate_hop(c))
        self.s.preview()

    def mutations(self):
        return [v for v in self.peer.events if v not in (1, 0x16, ("cw", 9))]

    def test_load_start_stop(self):
        self.s.start()
        self.s.stop()
        self.assertEqual(self.s.output, "STOPPED")
        self.assertEqual(self.mutations(), [0x17, 0x11, 0x13, 0x14, 0x17])

    def test_ordinary_hop_neutral_and_back(self):
        self.s.start()
        self.s.stop()
        self.hop()
        n = len(self.mutations())
        self.s.preload()
        self.assertEqual(
            self.mutations()[n:],
            [
                ("cw", 1),
                0x17,
                0x11,
                0x13,
                ("cw", 32),
                ("cw", 33),
                ("cw", 33),
                ("cw", 34),
                ("cw", 34),
                ("cw", 35),
            ],
        )
        self.s.start()
        self.s.stop()
        self.s.edit(dict(self.s.config, mode="CW"))
        self.s.preview()
        n = len(self.mutations())
        self.s.preload()
        self.assertEqual(self.mutations()[n:], [("cw", 1), 0x17, 0x11, 0x13])

    def test_unknown_start_blocks_replay(self):
        self.peer.lose = 0x14
        with self.assertRaises(UnknownOutcome):
            self.s.start()
        self.assertEqual(self.s.output, "UNKNOWN")
        before = self.peer.events.copy()
        with self.assertRaises(ValueError):
            self.s.start()
        self.assertEqual(self.peer.events, before)
        self.s.stop()
        self.assertFalse(self.s.loaded)
        self.assertEqual(self.s.output, "STOPPED")

    def test_failed_neutral_never_begins_hop(self):
        self.hop()
        self.peer.lose = 0x13
        with self.assertRaises(UnknownOutcome):
            self.s.preload()
        self.assertFalse(self.s.loaded)
        self.assertEqual(self.s.output, "UNKNOWN")
        self.assertNotIn(("cw", 32), self.peer.events)
        self.s.stop()
        self.assertEqual(self.mutations()[-1], ("cw", 1))
        self.assertEqual(self.s.output, "STOPPED")

    def test_unknown_stop_explicitly_repeated(self):
        self.s.start()
        self.peer.lose = 0x17
        with self.assertRaises(UnknownOutcome):
            self.s.stop()
        self.assertEqual(self.s.output, "UNKNOWN")
        self.assertFalse(self.s.loaded)
        self.s.stop()
        self.assertEqual(self.s.output, "STOPPED")
        self.assertEqual(self.mutations()[-2:], [0x17, 0x17])
