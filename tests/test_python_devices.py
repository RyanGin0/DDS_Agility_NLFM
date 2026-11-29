import struct
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "Host"))
from ddslab.devices import FpgaAdapter
from ddslab.devices.wire import cw_packet, decode_response, frame


class WireTests(unittest.TestCase):
    def test_golden_cw_query(self):
        packet = (ROOT / "audit/vectors/host_cwq2_query.bin").read_bytes()
        (tx,) = struct.unpack_from("<I", packet, 12)
        (epoch,) = struct.unpack_from("<I", packet, 36)
        self.assertEqual(cw_packet(tx, epoch, [9]), packet)

    def test_all_hop_commands_match_checked_in_host_packets(self):
        import json
        from ddslab.planning import cw_preview

        location = ROOT / "audit/vectors"
        manifest = json.loads((location / "cwq2_manifest.json").read_text())
        plan = cw_preview(manifest["parameters"])
        commands = [
            [9],
            plan["begin_command"],
            *plan["point_commands"],
            *([34, i, code - 1] for i, code in enumerate(plan["codes"])),
            [35],
        ]
        self.assertEqual(len(manifest["frames"]), len(commands))
        for f, args in zip(manifest["frames"], commands):
            with self.subTest(f["file"]):
                self.assertEqual(
                    cw_packet(f["transaction_id"], f["epoch"], args),
                    (location / f["file"]).read_bytes(),
                )

    def test_crc_and_transaction(self):
        raw = frame(0x81, 1, bytes(48))
        self.assertEqual(decode_response(raw, 1)[0], 0x81)
        with self.assertRaises(ValueError):
            decode_response(raw[:-1] + b"x", 1)
        with self.assertRaises(ValueError):
            decode_response(raw, 2)

    def test_mismatch_stops_before_any_other_command(self):
        calls = []

        def reply(request):
            calls.append(request)
            return frame(
                0x81,
                1,
                struct.pack(
                    "<12I",
                    65536,
                    0x31F,
                    524288,
                    65536,
                    0,
                    12,
                    1000,
                    2,
                    0x56313038,
                    0x30003,
                    128,
                    256,
                ),
            )

        fpga = FpgaAdapter("mock", 5001, 1, exchange=reply)
        with self.assertRaisesRegex(ValueError, "0x00000002"):
            fpga.connect()
        self.assertEqual([packet[6] for packet in calls], [1])
