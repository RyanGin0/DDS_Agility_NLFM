"""Golden SHA-256 values from f624e1f MATLAB R2026b offline compilation.

The .m entry was run on each input before porting; these hashes cover the full
header, compact coefficients, channel descriptors and measured correction LUT.
"""

import hashlib
import json
from pathlib import Path
import unittest
import sys

import numpy as np

ROOT = Path(__file__).resolve().parents[1] / "Host"
sys.path.insert(0, str(ROOT))

from ddslab.planning import (
    compile_plan,
    cw_preview,
    defaults,
    map_comp_rf,
    regenerate_hop,
)
from ddslab.planning.quality import (
    evaluate,
    pack_image,
    quantize_amplitude,
    quantize_phase,
)


class PlannerTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.default = defaults(ROOT)

    def test_matlab_compiler_vectors(self):
        runs = {
            "CW": "e2eca71aea6b774df748b2508ed8e0abddce7c3cdeaf3c043e5565456ff8b675",
            "LFM": "e65930848bfe681495fdf2919f024fe0b36aca5cf41569c2f5f31c552c074026",
            "NLFM": "ed3892fdd52767b32d4cde9dd3adc225cc5dddb79d4c039a537ea3174a755bd7",
            "RF_LFM": "0eeaf436f368c53e43404899ea9070597159c643419f48c706754fbc0584af5b",
            "RF_NLFM": "65e72ceab55e0462f10a5d66c73107d20a73878427d7d95a06003387de088f55",
            "HOP": "01bb2fd87713a5b416768de2033cbdfa2aef530fe75e037237868ddaffea95d2",
            "hold": "e90bf3d29b060ee476a3187fb122d41ce7c93507756a3caa315ebf72480e5345",
            "strict": "e90bf3d29b060ee476a3187fb122d41ce7c93507756a3caa315ebf72480e5345",
            "stitch": "7dafaab921f96d0b5ddb2df58a016a5ea80805aba6d2870b1cb89071dcbb5912",
        }
        for name, expected in runs.items():
            with self.subTest(name=name):
                c = dict(self.default, mode=name)
                if name.startswith("RF_"):
                    c.update(
                        mode=name[3:], frequency_input="RF", f0_hz=6.5e9, f1_hz=11.5e9
                    )
                elif name in ("hold", "strict"):
                    c.update(
                        mode="LFM",
                        stitch_start_mhz=6800,
                        stitch_stop_mhz=9600,
                        comp_rf_duration_s=10e-6,
                        compensation_enabled=True,
                        h_boundary_policy=name,
                        quality_file="@models/3ce5f7585c36bef5d3a3e5bbb3e8c492f092d8f0b76f01b08e3f78ee847ef88d.mat",
                    )
                    c = map_comp_rf(c)
                elif name == "stitch":
                    c.update(mode="LFM", lfm_custom_channels=True, stitch_enabled=True)
                b = compile_plan(c, ROOT)
                self.assertEqual(hashlib.sha256(b["packet"]).hexdigest(), expected)
                self.assertEqual(b["packet_is_transport_frame"], name != "HOP")
                if name in ("hold", "strict"):
                    self.assertTrue(Path(b["settings"]["quality_file"]).is_file())
                    self.assertEqual(
                        b["compensation_model_sha256"], Path(c["quality_file"]).stem
                    )

    def test_matlab_delivered_presets(self):
        golden = {
            "current_lfm_compensation": "d4ecef57090a061460625c8e02db3a7cd4d725b2552216980f076750d065d3e8",
            "hop_random": "6d238a320b126fbb7f91ddb685aba6bcab07bd3f20945990e7c95927d59c9c73",
            "hop_sequence": "fad918df4a637eb1ae3e20db133e4e82d32a16db68fb1afa4d184f3a84ba6149",
            "RF_HOP_6p5_11p5GHz_random": "a1f45c4fcf473989c96254bfef1d79c2be09e84bf8206d9b6ee6a06f3252d025",
            "RF_HOP_6p5_11p5GHz_sequence": "04ed3d14da58aacf0fce1f2007b558bd78289a274383ce82c66e7e3004f5d498",
            "RF_NLFM_6p5_11p5GHz_500us": "b13054bbec6a17c90f5120221f6918ea330eea4c9d66574a8a629150d8b653d4",
        }
        for name, digest in golden.items():
            with self.subTest(name=name):
                c = json.loads(
                    (ROOT / "app/resources/presets" / (name + ".json")).read_text(
                        encoding="utf-8"
                    )
                )["config"]
                self.assertEqual(
                    hashlib.sha256(compile_plan(c, ROOT)["packet"]).hexdigest(), digest
                )

    def test_hop_stale_sequence_is_rejected(self):
        c = regenerate_hop(dict(self.default, mode="HOP", hop_point_count=4))
        c["codes"].reverse()
        with self.assertRaises(ValueError):
            compile_plan(c, ROOT)

    def test_custom_sequence_may_repeat_but_must_cover_highest_index(self):
        c = dict(
            self.default,
            hop_custom_table=True,
            hop_custom_hz=[7e9, 8e9, 9e9],
            codes=[3, 3, 1],
        )
        self.assertEqual(regenerate_hop(c)["hop_preview_codes"][:6], [3, 3, 1] * 2)
        with self.assertRaises(ValueError):
            regenerate_hop(dict(c, codes=[1, 1]))

    def test_no_extrapolation_unless_selected(self):
        meta = dict(
            logical_channel=0,
            valid_band_hz=[100, 200],
            min_magnitude=0.001,
            physical_port="x",
            reference_plane="p",
            frequency_mapping="m",
            calibration_id="id",
        )
        m = dict(freq_hz=[90, 150, 210], response=[1 + 0j, 2j, -4 + 0j], metadata=meta)
        with self.assertRaises(ValueError):
            evaluate(m, [99], "strict")
        self.assertEqual(evaluate(m, [99], "hold")[0], evaluate(m, [100], "strict")[0])

    def test_point_words_match_archived_frames(self):
        import struct
        from zlib import crc32

        q = dict(
            rf_GHz=[7, 8, 9, 11],
            codes=[1, 3, 2, 4],
            phase_deg=[0, 90, 180, 270],
            amplitude=0.5,
            random_seed=7,
        )
        points = cw_preview(q)["point_commands"]
        for i, commands in enumerate(points):
            raw = (
                ROOT.parent / "audit/vectors" / f"host_cwq2_point_{i}.bin"
            ).read_bytes()
            self.assertEqual(list(struct.unpack_from("<8I", raw, 40)), commands)
            self.assertEqual(crc32(raw[32:]), struct.unpack_from("<I", raw, 20)[0])

    def test_image_validation_prevents_wrap(self):
        desc = dict(
            start_word=0,
            length_words=1,
            f_cw=2,
            k_cw=0,
            lut_hold_cycles=1,
            lut_entries=[-1],
        )
        with self.assertRaises(ValueError):
            pack_image([desc, dict(desc, start_word=1)], 1)

    def test_image_roundtrip_and_damaged_header(self):
        from ddslab.planning import unpack_image

        d = dict(
            start_word=0,
            length_words=2,
            f_cw=123,
            k_cw=0,
            lut_hold_cycles=1,
            lut_entries=[43, 19],
        )
        raw = pack_image([d, dict(d, start_word=2)], 3)
        np.testing.assert_array_equal(unpack_image(raw)["ch1"]["lut_entries"], [43, 19])
        corrupt = bytearray(raw)
        corrupt[24] ^= 3
        with self.assertRaises(ValueError):
            unpack_image(corrupt)

    def test_dac_quantization(self):
        np.testing.assert_array_equal(
            quantize_phase(np.array([0, np.pi, 2 * np.pi, -np.pi / 2])),
            [0, 32768, 0, 49152],
        )
        np.testing.assert_array_equal(
            quantize_amplitude(np.array([0, 1 / 131072, 1])), [0, 1, 65535]
        )

    def test_hop_neutral_is_independent_of_incompatible_settings(self):
        c = dict(
            self.default,
            mode="HOP",
            quality_file="missing.mat",
            compensation_enabled=True,
            stitch_enabled=True,
            frequency_input="RF",
            pulse_s=0.001,
            phase_deg=91,
            amplitude=0.98,
        )
        result = compile_plan(c, ROOT)
        neutral = result["report"]["neutral_packet"]
        self.assertEqual(
            hashlib.sha256(neutral).hexdigest(),
            "6072a93c2e035ff2a4466427ee925d65fe4bb73d4ae4ba4a71397ad8368b5863",
        )
        self.assertEqual(result["report"]["neutral_zones"], [1, 1])

    def test_waveform_controller_standalone_presets(self):
        from ddslab.planning import compile_wire, preset

        vectors = {
            "cw": "0ca797e994e2c97527968c6ac1ecea22f3e6dce3147f8b8f8f9d8cdf40232a8a",
            "lfm": "eba68b4888cd1abc36c5cf18b437a3de24dc41f812362595e5eff9fcabafb0b6",
            "nlfm": "d88bba0fa4d7d2aead72e60d43157be16fbf53ee7daafc872ea74b169ed95a4b",
            "stitch": "7a8aaf0f694a279051843c27f05026042c9b95ecf789be82215aeef8489abcaa",
        }
        for name, expected in vectors.items():
            with self.subTest(name=name):
                self.assertEqual(
                    hashlib.sha256(compile_wire(preset(name))[0]).hexdigest(), expected
                )
        with self.assertRaises(ValueError):
            compile_wire(preset("quality"))

    def test_standalone_correction_contracts(self):
        from ddslab.planning import apply_gain
        from ddslab.planning.quality import reference, validate_config

        samples = np.array([-32768, 32767, 16], dtype=np.int16)
        np.testing.assert_array_equal(
            apply_gain(samples, np.uint16(65535)), [-32768, 32766, 15]
        )
        np.testing.assert_array_equal(
            apply_gain(samples, np.uint16(0), bypass=True), samples
        )
        t = np.array([2.0, 2.5, 3.0])
        target = dict(
            start_hz=2.0,
            stop_hz=4.0,
            origin_s=2.0,
            duration_s=1.0,
            phase0_rad=0.0,
            reference_plane="test",
        )
        f, p = reference(t, target)
        np.testing.assert_allclose(f, [2, 3, 4])
        np.testing.assert_allclose(p, [0, 2.5 * np.pi, 6 * np.pi])
        desc = dict(
            start_word=0,
            length_words=1,
            f_cw=123,
            k_cw=0,
            lut_hold_cycles=1,
            lut_entries=0,
            lut_length=1,
        )
        c = dict(
            transaction_id=1,
            pri_max=1,
            dpd_enable=1,
            lut_format=1,
            ch0=desc,
            ch1=dict(desc, start_word=1),
        )
        self.assertEqual(validate_config(c)["ch0"]["f_cw"], 123)
        for key, value in [
            ("lut_format", 0),
            ("transaction_id", 0),
            ("dpd_enable", 3),
            ("pri_max", 0),
        ]:
            with self.subTest(key=key), self.assertRaises(ValueError):
                validate_config(dict(c, **{key: value}))

    def test_original_standalone_input_hash(self):
        from ddslab.planning import compile_link_channel

        meta = dict(
            logical_channel=0,
            physical_port="test port",
            reference_plane="test plane",
            frequency_mapping="known mapping",
            calibration_id="synthetic",
            valid_band_hz=[1.0, 4.0],
            min_magnitude=0.011,
        )
        model = dict(freq_hz=[1.0, 4.0], response=[1.0, 2j], metadata=meta)
        samples = dict(
            kind="synthetic",
            baseline_phase_rad=np.zeros(16),
            target_phase_rad=np.zeros(16),
            frequency_hz=np.full(16, 2.0),
        )
        profile = dict(
            max_amplitude_ripple_db=1.0,
            max_phase_rms_rad=1.0,
            max_frequency_rms_hz=10e9,
            min_residual_sfdr_db=-100.0,
        )
        result = compile_link_channel(samples, model, 1, profile)
        self.assertEqual(
            result["input_sha256"],
            "CBF9A6341AF4301AC03E2F93047177D9632A924AE74E37EF79F7CF3353A70696",
        )

    def test_temporal_and_frequency_limits(self):
        for updates in [
            dict(pulse_s=0.159e-6),
            dict(pulse_s=500.001e-6, pri_s=0.001),
            dict(pri_s=200.0004e-6),
            dict(f0_hz=3.3e9),
            dict(mode="RF"),
            dict(amplitude=-0.1),
        ]:
            with self.subTest(updates=updates), self.assertRaises(ValueError):
                compile_plan(dict(self.default, **updates), ROOT)
        for t in [0.16e-6, 500e-6]:
            plan = compile_plan(dict(self.default, pulse_s=t, pri_s=0.001), ROOT)
            self.assertEqual(plan["quantization"]["sample_count"], round(t * 6.4e9))

    def test_negative_cross_band_nlfm(self):
        with self.assertRaises(ValueError):
            compile_plan(
                dict(
                    self.default,
                    mode="NLFM",
                    frequency_input="RF",
                    f0_hz=10e9,
                    f1_hz=8e9,
                ),
                ROOT,
            )
