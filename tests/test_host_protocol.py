"""Offline host framing/compilation regression tests. Never opens sockets."""
import copy
from pathlib import Path
import struct
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'MATLAB/app/source/python'))
from waveform_compiler import protocol as wire
from waveform_compiler.compiler import compile_config


def config(kind='NLFM'):
    ch = dict(kind=kind, shape='quadratic', start_MHz=100,
              stop_MHz=100 if kind == 'CW' else 200, width_us=10,
              delay_us=0, amplitude=.5, phase_deg=0)
    return dict(schema=3, mode='NLFM_DEMO' if kind == 'NLFM' else 'LFM_QUALITY',
                compensation=False, lab=dict(enabled=True), pri_us=100,
                dac=dict(nyquist=[1, 1]), ch=[ch, copy.deepcopy(ch)])


def change_header(packet, offset, value):
    packet = bytearray(packet)
    struct.pack_into('<I', packet, offset, value)
    struct.pack_into('<I', packet, 24, 0)
    struct.pack_into('<I', packet, 24, wire.crc(packet[:wire.HEADER]))
    return bytes(packet)


class ProtocolTests(unittest.TestCase):
    def setUp(self):
        self.packet, self.report = compile_config(config())

    def test_all_current_kinds_roundtrip(self):
        for kind in ('CW', 'LFM', 'NLFM'):
            with self.subTest(kind=kind):
                packet, report = compile_config(config(kind))
                result = wire.unpack(packet)
                self.assertEqual(len(result['profiles']), 2)
                self.assertEqual(len(result['slots']), 1)
                self.assertFalse(report['hardware_or_rf_acceptance'])

    def test_changed_plan_identity_rejected(self):
        for offset, value in ((8, 32), (28, 1), (32, 0), (36, 2),
                              (44, 0), (100, 4), (104, 1)):
            with self.subTest(offset=offset):
                with self.assertRaises(ValueError):
                    wire.unpack(change_header(self.packet, offset, value))

    def test_payload_corruption_rejected(self):
        packet = bytearray(self.packet)
        packet[-1] ^= 1
        with self.assertRaises(ValueError):
            wire.unpack(packet)

    def test_empty_plan_rejected_even_with_valid_crcs(self):
        packet = bytearray(self.packet[:wire.HEADER])
        for offset in (16, 20, 44, 72, 76, 80, 84, 88, 92, 96, 100, 104):
            struct.pack_into('<I', packet, offset, 0)
        packet = change_header(packet, 204, 7)
        with self.assertRaises(ValueError):
            wire.unpack(packet)

    def test_retired_mode_rejected_with_valid_crc(self):
        for flags in (7, 23):
            with self.subTest(flags=flags):
                packet = change_header(self.packet, 204, flags)
                packet = change_header(packet, 172, 2)
                with self.assertRaises(ValueError):
                    wire.unpack(packet)

    def test_advanced_quality_keeps_zero_segment_fk_profiles(self):
        cfg = config('CW')
        cfg['lab']['enabled'] = False
        profiles = [wire.profile(2+i, i, 1, 400, 0, 0, [0, 0, 0, 0])
                    for i in range(2)]
        slots = [wire.slot(0, 4000, [2, 3], [0, 0], [0, 0], [16, 16])]
        packet = wire.frame(profiles, slots, [], cfg)
        decoded = wire.unpack(packet)
        self.assertEqual(decoded['segments'], [])
        self.assertEqual(len(decoded['profiles']), 2)

    def test_single_disabled_channel_retained(self):
        cfg = config()
        cfg['ch'][1]['enabled'] = False
        packet, _ = compile_config(cfg)
        slot = wire.unpack(packet)['slots'][0]
        self.assertEqual(struct.unpack_from('<I', slot, 20)[0], 0)

    def test_all_disabled_rejected(self):
        cfg = config()
        for ch in cfg['ch']:
            ch['enabled'] = False
        with self.assertRaises(ValueError):
            compile_config(cfg)

    def test_fine_tail_and_fractional_advance(self):
        cfg = config('LFM')
        cfg['ch'][0].update(width_us='1.00015625', delay_us='0.0003125', advance_ps=50)
        _, report = compile_config(cfg)
        self.assertEqual(report['profiles'][0]['sample_count'], 6401)
        self.assertEqual(report['profiles'][0]['fine'], 2)
        self.assertEqual(report['profiles'][0]['tail'], 1)

    def test_global_quadratic_seam(self):
        cfg = config()
        cfg['dac']['nyquist'] = [1, 2]
        cfg['nlfm'] = dict(global_duration_us=10)
        for i, ch in enumerate(cfg['ch']):
            ch.update(start_MHz=3200*i, stop_MHz=3200*(i+1))
        packet, report = compile_config(cfg)
        wire.unpack(packet)
        self.assertTrue(report['digital_seam_state_exact'])

    def test_width_limits_and_nyquist_zones(self):
        for kind in ('CW', 'LFM', 'NLFM'):
            for width in (.16, 500):
                for zone in (1, 2):
                    with self.subTest(kind=kind, width=width, zone=zone):
                        cfg = config(kind)
                        cfg['pri_us'] = 1000
                        cfg['dac']['nyquist'] = [zone, zone]
                        for ch in cfg['ch']:
                            ch['width_us'] = width
                            ch['start_MHz'] += 3200*(zone-1)
                            ch['stop_MHz'] += 3200*(zone-1)
                        packet, report = compile_config(cfg)
                        wire.unpack(packet)
                        self.assertEqual(report['profiles'][0]['sample_count'], round(width*6400))


if __name__ == '__main__':
    unittest.main()
