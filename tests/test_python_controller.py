"""User-visible session rules exercised without contacting equipment."""

import json
from pathlib import Path
import shutil
import sys
import tempfile
import unittest

HOST = Path(__file__).resolve().parents[1] / "Host"
sys.path.insert(0, str(HOST))
from ddslab.config import Configuration
from ddslab.session import Session


class Fpga:
    def __init__(self, *args, **kwargs):
        self.active = self.loaded = False

    def status(self):
        return {
            "status": {
                "hardware_fault": False,
                "running": self.active,
                "armed": False,
                "preloaded": self.loaded,
            }
        }

    connect = status

    def preload(self, packet, zones):
        self.loaded = True
        return self.status()

    def start(self):
        self.active = True
        return self.status()

    def stop(self):
        self.active = False
        return self.status()

    def disconnect(self):
        pass


class SessionTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        shutil.copy(HOST / "paths.json", self.root)
        shutil.copytree(HOST / "app/config", self.root / "app/config")
        self.conf = Configuration(self.root)
        self.session = Session(self.conf, fpga_factory=Fpga)
        self.session.edit(
            {
                **self.session.config,
                "mode": "CW",
                "frequency_input": "DAC",
                "f0_hz": 250e6,
                "f1_hz": 250e6,
                "compensation_enabled": False,
                "lfm_custom_channels": False,
                "stitch_enabled": False,
            }
        )

    def test_scope_schema_and_firmware_are_authoritative(self):
        self.assertEqual(self.session.config["scope_model"], "DSOZ592A")
        self.assertEqual(self.session.config["scope_trigger_source"], "AUX")
        self.assertEqual(self.session.config["expected_build_id"], "0x88FF40F6")

    def test_preview_load_start_stop_and_edit_invalidation(self):
        s = self.session
        with self.assertRaises(ValueError):
            s.start()
        s.connect_fpga()
        s.preview()
        s.preload()
        s.start()
        with self.assertRaises(ValueError):
            s.edit({**s.config, "f0_hz": 300e6})
        s.stop()
        s.edit({**s.config, "f0_hz": 300e6})
        with self.assertRaises(ValueError):
            s.start()

    def test_invalid_instrument_document_allows_preview_only_until_corrected(self):
        path = self.conf.instrument_path
        valid = self.conf.instruments
        path.write_text("{", encoding="utf-8")
        conf = Configuration(self.root)
        s = Session(conf, fpga_factory=Fpga)
        s.edit(
            {
                **s.config,
                "mode": "CW",
                "frequency_input": "DAC",
                "f0_hz": 250e6,
                "amplitude": 0.2,
                "compensation_enabled": False,
                "stitch_enabled": False,
            }
        )
        self.assertEqual(s.preview()["mode"], "CW")
        for operation in (s.connect_fpga, s.connect_scope, s.stop):
            with self.assertRaisesRegex(ValueError, "仪器配置无效"):
                operation()
        self.assertIsNone(s.fpga)
        self.assertIsNone(s.scope)
        conf.save_instruments(valid)
        s.edit(conf.with_instruments(s.config))
        s.connect_fpga()
        self.assertEqual(s.output, "STOPPED")

    def test_missing_and_damaged_user_settings_allow_offline_defaults(self):
        path = self.conf.default_path
        path.unlink(missing_ok=True)
        first = Configuration(self.root)
        self.assertEqual(Session(first).config["scope_model"], "DSOZ592A")
        self.assertTrue(first.default_file_matches({}))
        path.write_text("{", encoding="utf-8")
        broken = Configuration(self.root)
        self.assertTrue(broken.default_error)
        self.assertTrue(Session(broken).config["expected_build_id"])
        self.assertFalse(broken.default_file_matches({}))
        self.assertEqual(path.read_text(encoding="utf-8"), "{")

    def test_external_firmware_change_blocks_preload(self):
        s = self.session
        s.connect_fpga()
        s.preview()
        path = self.conf.paths["capabilities_file"]
        doc = json.loads(path.read_text("utf-8"))
        doc["selected_firmware"] = "legacy_qspi"
        path.write_text(json.dumps(doc), encoding="utf-8")
        with self.assertRaises(ValueError):
            s.preload()
        self.assertEqual(s.stop()["status"]["running"], False)
