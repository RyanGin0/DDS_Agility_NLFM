"""Selected LAB firmware channel-enable compatibility; no hardware claims."""
import copy
import hashlib
import json
from pathlib import Path
import struct
import sys
import unittest

from waveform_compiler import compiler, protocol as wire
from plan_config import config
from test_compact_compiler import lab_config, quality_fixture


def cases():
    configs = [lab_config(), dict(lab_config('LFM', '', 500), mode='LFM_QUALITY', compensation=False),
               dict(config('CW', '', 20), lab={'enabled': True})]
    return configs


def enables(packet):
    return [[struct.unpack_from('<I', s, off)[0] for off in (8, 20)] for s in wire.unpack(packet)['slots']]


class ChannelEnableTests(unittest.TestCase):
    def test_default_packets_byte_identical_to_before_change(self):
        expected = ['04667892c9e0a9372feabff216ae337c426f87534e30b77eba2c1df6e8f3f9ae',
                    '67499afdb4aadc512cd66b2441601b75821d9af26db60f974757405133215d99',
                    '80e6b86c833c5a16124651f59e0acb82b76a6aa9d30a1ab7672afcc0804e8592']
        for cfg, sha in zip(cases(), expected):
            default, _ = compiler.compile_config(cfg)
            self.assertEqual(hashlib.sha256(default).hexdigest(), sha)
            groups = [cfg]
            for group in groups:
                for ch in group['ch']: ch['enabled'] = True
            explicit, report = compiler.compile_config(cfg)
            self.assertEqual(default, explicit)
            self.assertTrue(all(row['enabled'] for row in report['profiles']))

    def test_single_channel_disable_preserves_waveform_and_gain(self):
        for original in cases()[:3]:
            baseline, base_report = compiler.compile_config(original)
            for off in (0, 1):
                cfg = copy.deepcopy(original); cfg['ch'][off]['enabled'] = False
                packet, report = compiler.compile_config(cfg)
                self.assertEqual(enables(packet), [[int(off!=0), int(off!=1)]])
                self.assertEqual([row['enabled'] for row in report['profiles']], [off!=0, off!=1])
                self.assertEqual(wire.unpack(packet)['profiles'], wire.unpack(baseline)['profiles'])
                self.assertEqual(wire.unpack(packet)['segments'], wire.unpack(baseline)['segments'])
                self.assertEqual([row['amplitude'] for row in report['profiles']], [row['amplitude'] for row in base_report['profiles']])
                self.assertEqual([row['segments'] for row in report['profiles']], [row['segments'] for row in base_report['profiles']])

    def test_retired_waveform_groups_rejected(self):
        cfg=lab_config(width=50);cfg['mode']='AGILE'
        with self.assertRaises(ValueError):compiler.compile_config(cfg)

    def test_quality_h_compensation_lut_preserved_when_one_channel_disabled(self):
        original, correction, _ = quality_fixture()
        baseline, _ = compiler.compile_config(original, correction)
        parsed = wire.unpack(baseline)
        for off in (0, 1):
            cfg = copy.deepcopy(original); cfg['ch'][off]['enabled'] = False
            packet, _ = compiler.compile_config(cfg, correction)
            self.assertEqual(enables(packet), [[int(off!=0), int(off!=1)]])
            decoded = wire.unpack(packet)
            for name in ('profiles', 'segments', 'lut'): self.assertEqual(decoded[name], parsed[name])

    def test_both_disabled_and_nonlogical_rejected_before_transport(self):
        for cfg in cases():
            groups = [cfg]
            for ch in groups[-1]['ch']: ch['enabled'] = False
            with self.assertRaisesRegex(ValueError, 'both channels disabled.*STOP'): compiler.compile_config(cfg)
        for value in (0, 1, None, '', 'false', [], {}):
            cfg = lab_config(); cfg['ch'][0]['enabled'] = value
            with self.assertRaisesRegex(ValueError, 'enabled must be logical'): compiler.compile_config(cfg)

    def test_stitch_requires_two_active_channels(self):
        cfg = cases()[1]; cfg['ch'][1]['enabled'] = False
        cfg['stitch'] = dict(enabled=True, mapping=dict(reference_plane='test', link_id='test', ch=[{},{}]))
        with self.assertRaisesRegex(ValueError, 'stitch requires both channels enabled'): compiler.compile_config(cfg)

    def test_crc_and_untrusted_slot_enable_rejected(self):
        packet, _ = compiler.compile_config(lab_config())
        corrupt = bytearray(packet); corrupt[-1] ^= 1
        with self.assertRaisesRegex(ValueError, 'CRC'): wire.unpack(corrupt)
        slot_start = 256 + struct.unpack_from('<I', packet, 88)[0]
        for pair in ((0,0), (2,1), (1,2)):
            bad = bytearray(packet)
            for off, value in zip((8,20), pair): struct.pack_into('<I', bad, slot_start+off, value)
            struct.pack_into('<I', bad, slot_start+60, wire.crc(bad[slot_start:slot_start+60]))
            struct.pack_into('<I', bad, 44, wire.crc(bad[256:]))
            struct.pack_into('<I', bad, 20, wire.crc(bad[256:]))
            bad[24:28] = bytes(4); struct.pack_into('<I', bad, 24, wire.crc(bad[:256]))
            with self.assertRaisesRegex(ValueError, 'channel enable'): wire.unpack(bad)


def export_packets(directory):
    """Reproducible actual compiler inputs for the unchanged-production C test."""
    out = Path(directory); out.mkdir(parents=True, exist_ok=True)
    rows = []
    for name, original in zip(('nlfm500', 'quality500', 'cw20'), cases()[:3]):
        for pair in ((False, True), (True, False)):
            cfg = copy.deepcopy(original)
            for ch, value in zip(cfg['ch'], pair): ch['enabled'] = value
            packet, report = compiler.compile_config(cfg)
            label = name + '_' + ''.join(str(int(v)) for v in pair)
            (out / (label+'.bin')).write_bytes(packet)
            rows.append(dict(label=label, sha256=report['content_sha256'], enables=list(pair)))
    (out/'packets.json').write_text(json.dumps(rows, indent=2), encoding='utf-8')
    print(' '.join(row['label'] for row in rows))


if __name__ == '__main__':
    if len(sys.argv)==3 and sys.argv[1]=='--export': export_packets(sys.argv[2])
    else: unittest.main()
