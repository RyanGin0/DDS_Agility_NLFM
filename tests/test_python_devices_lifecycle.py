"""The production adapter talks to a stateful DPD1 peer; no RF or board is accessed."""

from pathlib import Path
import struct
import sys
import threading
from unittest.mock import patch
import unittest
import zlib

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "Host"))
from ddslab.devices import FpgaAdapter, UnknownOutcome
from ddslab.devices.wire import frame
from waveform_compiler import protocol


class Peer:
    def __init__(self):
        self.plan = self.mode = self.op = self.generation = 0
        self.running = self.sealed = False
        self.events = []
        self.epoch = 10
        self.lose = None

    def snapshot(self):
        s = [0] * 64
        s[0], s[3], s[4], s[17], s[18] = (
            self.mode,
            self.generation,
            self.running,
            self.sealed,
            not self.running,
        )
        s[40], s[43], s[45], s[53:56] = 0x43575132, 1, self.epoch, [256, 256, 7]
        return s

    def exchange(self, request):
        (h,) = struct.unpack_from("<H", request, 8)
        tx, size, pcrc, hcrc = struct.unpack_from("<4I", request, 12)
        header = bytearray(request[:h])
        header[24:28] = bytes(4)
        assert (
            len(request) == h + size
            and zlib.crc32(header) == hcrc
            and zlib.crc32(request[h:]) == pcrc
        )
        event = request[6]
        if event == 1:
            ret, data = (
                0x81,
                [
                    65536,
                    0x31F,
                    524288,
                    65536,
                    0,
                    12,
                    1000,
                    123,
                    0x56313038,
                    0x30003,
                    128,
                    256,
                ],
            )
        elif event == 0x16:
            data = [0] * 64
            data[:6] = [
                self.epoch,
                self.op,
                self.plan,
                self.generation,
                self.generation,
                self.generation,
            ]
            data[7], data[9], data[10], data[13] = (
                self.running,
                self.sealed,
                not self.sealed,
                self.mode,
            )
            data[16:] = self.snapshot()[:48]
            ret = 0x97
        elif event == 0x11:
            assert not self.running
            self.sealed = False
            data, ret = [*struct.unpack_from("<2I", request, h), 1, 1], 0x92
        elif event == 0x1B:
            magic, epoch, opcode = struct.unpack_from("<3I", request, 32)
            assert magic == 0x43575132 and (opcode == 9 or epoch == self.epoch)
            if opcode == 1:
                self.running = False
            elif opcode == 32:
                assert self.sealed and not self.running
                self.mode, self.sealed = 3, False
            elif opcode == 35:
                self.sealed = True
            elif opcode == 36:
                assert self.sealed
                self.running = True
            data, ret = self.snapshot(), 0x9B
            event = ("cw", opcode)
        else:
            self.op, epoch = struct.unpack_from("<II", request, 48)
            assert epoch == self.epoch
            ret = {0x17: 0x96, 0x13: 0x94, 0x14: 0x95, 0x15: 0x95}[event]
            if event in (0x13, 0x15):
                assert not self.running
                self.generation += 1
                (self.plan,) = struct.unpack_from("<I", request, 40)
                (self.mode,) = struct.unpack_from("<I", request, 172)
                self.sealed = True
            self.running = event in (0x14, 0x15)
            data = [self.op, self.plan, self.generation, 0, 0, 0, self.mode, 0]
        self.events.append(event)
        if self.lose == event:
            self.lose = None
            raise TimeoutError("lost terminal ACK")
        return frame(ret, tx, struct.pack(f"<{len(data)}I", *data))


class LifecycleTests(unittest.TestCase):
    def setUp(self):
        self.peer = Peer()
        self.device = FpgaAdapter("offline", 5001, 123, exchange=self.peer.exchange)
        self.device.connect()
        self.plan = (ROOT / "audit/vectors/host_cw_schema3.bin").read_bytes()

    def test_plan_load_start_stop(self):
        self.assertEqual(self.peer.events, [1, 0x16])
        self.assertTrue(self.device.preload(self.plan)["preloaded"])
        self.assertTrue(self.device.start()["hardware_running"])
        self.assertFalse(self.device.stop()["hardware_running"])
        self.assertEqual(
            [v for v in self.peer.events if v not in (1, 0x16)],
            [0x17, 0x11, 0x13, 0x14, 0x17],
        )

    def test_apply_does_not_send_second_start(self):
        self.assertTrue(self.device.generate(self.plan)["effective"])
        self.assertNotIn(0x14, self.peer.events)

    def test_lost_ack_reconciles_from_matching_status_without_replay(self):
        self.device.preload(self.plan)
        self.peer.lose = 0x14
        with self.assertRaises(UnknownOutcome):
            self.device.start()
        self.assertTrue(self.device.unknown)
        st = self.device.status()
        self.assertFalse(st["unknown_outcome"])
        self.assertEqual(st["receipt"]["basis"], "PS_STATUS_OPERATION")
        self.assertTrue(st["hardware_running"])
        self.assertEqual(self.peer.events.count(0x14), 1)
        self.assertFalse(self.device.stop()["hardware_running"])

    def test_changed_epoch_forgets_local_plan(self):
        self.device.preload(self.plan)
        self.peer.epoch += 1
        self.assertTrue(self.device.status()["unknown_outcome"])
        with self.assertRaises(UnknownOutcome):
            self.device.start()
        self.assertFalse(self.device.stop()["unknown_outcome"])
        self.device.connect()
        with self.assertRaises(ValueError):
            self.device.start()

    def test_reject_corrupt_plan_before_stop(self):
        old = self.peer.events.copy()
        with self.assertRaises(ValueError):
            self.device.preload(self.plan[:-1])
        self.assertEqual(self.peer.events, old)

    def test_non_neutral_preload_can_never_begin_hop(self):
        old = self.peer.events.copy()
        with self.assertRaisesRegex(ValueError, "zero"):
            self.device.preload_hop(
                [32, 1, 1, 0, 7], [[33, 0, 0, 0, 1, 0, 0, 100]], [1], self.plan
            )
        self.assertEqual(self.peer.events, old)

    def test_explicit_stop_recovers_lost_stop(self):
        self.device.preload(self.plan)
        self.device.start()
        self.peer.lose = 0x17
        with self.assertRaises(UnknownOutcome):
            self.device.stop()
        self.assertFalse(self.device.stop()["hardware_running"])
        self.assertEqual(self.peer.events.count(0x17), 3)

    def test_emergency_stop_during_start_cancels_obsolete_receipt(self):
        self.device.preload(self.plan)
        started, release = threading.Event(), threading.Event()
        errors, receipts = [], []

        def exchange(packet):
            ack = self.peer.exchange(packet)
            if packet[6] == 0x14:
                started.set()
                self.assertTrue(release.wait(5))
            return ack

        self.device.exchange = exchange

        def perform(op):
            try:
                receipts.append(op())
            except RuntimeError as e:
                errors.append(e)

        start = threading.Thread(target=perform, args=(self.device.start,))
        start.start()
        self.assertTrue(started.wait(5))
        # STOP invalidates the generation before waiting for the current exchange.
        stopping = threading.Event()
        original = self.device._read

        def read():
            stopping.set()
            return original()

        with patch.object(self.device, "_read", read):
            stop = threading.Thread(target=perform, args=(self.device.stop,))
            stop.start()
            self.assertTrue(stopping.wait(5))
            release.set()
            stop.join(5)
            start.join(5)
        self.assertEqual(len(errors), 1)
        self.assertEqual(len(receipts), 1)
        self.assertFalse(receipts[0]["hardware_running"])
        self.assertFalse(self.peer.running)

    def test_reject_incomplete_hop_before_network(self):
        old = self.peer.events.copy()
        with self.assertRaises(ValueError):
            self.device.preload_hop([32, 1, 2, 0, 1], [], [1], self.plan)
        self.assertEqual(self.peer.events, old)

    def test_hop_transition_and_resume_ordinary(self):
        # Derive an actual zero-amplitude neutral ordinary preload preserving valid table CRCs.
        data = protocol.unpack(self.plan)
        profiles, slots, segments = data["profiles"], data["slots"], data["segments"]
        neutral = []
        for seg in segments:
            out = bytearray(seg)
            out[44:76] = bytes(32)
            struct.pack_into("<I", out, 84, zlib.crc32(out[:84]))
            neutral.append(bytes(out))
        plan = protocol.frame(
            profiles, slots, neutral, {"mode": "LFM_QUALITY", "lab": {"enabled": True}}
        )
        self.device.preload_hop(
            [32, 1, 1, 0, 7], [[33, 0, 0, 0, 1, 0, 0, 100]], [1], plan
        )
        self.assertTrue(self.device.start()["ready"])
        self.assertFalse(self.device.stop()["running"])
        self.assertTrue(self.device.preload(self.plan)["preloaded"])
        self.assertIn(("cw", 35), self.peer.events)
