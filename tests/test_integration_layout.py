"""Offline checks that GUI and FPGA verification use one waveform compiler."""
import json
import os
from pathlib import Path
import subprocess
import sys
import unittest

ROOT = Path(__file__).resolve().parents[1]
CANONICAL = ROOT / "MATLAB/app/source/python"
COMPATIBILITY = ROOT / "FPGA/python"


def probe(import_root):
    script = """
import hashlib, json
from waveform_compiler import compiler, protocol
from pathlib import Path
hashes = []
for kind in ('CW', 'LFM', 'NLFM'):
    cfg = dict(schema=3, lab=dict(enabled=True), mode='NLFM_DEMO',
               compensation=False, pri_us='10', dac=dict(nyquist=[1, 1]),
               ch=[dict(kind=kind, shape='quadratic', start_MHz=250+300*c,
                        stop_MHz=250+300*c+(0 if kind=='CW' else 200),
                        width_us='3', delay_us='0', amplitude='.5', enabled=True,
                        phase_deg=0, advance_ps=0, phase_trim_deg=0) for c in range(2)])
    packet, report = compiler.compile_config(cfg)
    protocol.unpack(packet)
    hashes.append(hashlib.sha256(packet).hexdigest())
print(json.dumps(dict(source=str(Path(compiler.__file__).resolve()), hashes=hashes)))
"""
    env = dict(os.environ, PYTHONPATH=str(import_root))
    result = subprocess.run([sys.executable, "-c", script], cwd=ROOT,
                            env=env, check=True, text=True, capture_output=True)
    return json.loads(result.stdout)


class IntegratedCompilerTests(unittest.TestCase):
    def test_frontend_does_not_claim_a_new_matching_hardware_build(self):
        cap = json.loads((ROOT / "MATLAB/app/config/firmware_capabilities.json").read_text())
        versions = cap["firmware_versions"]
        self.assertEqual(versions["legacy_qspi"]["build_status"], "HISTORICAL_IDENTITY_REBUILD_REQUIRED")
        self.assertEqual(versions["legacy_qspi"]["expected_build_id"], "0x187D9B3C")
        self.assertIn(cap["selected_firmware"], versions)
        candidate = versions["jtag_20261120"]
        self.assertEqual(candidate["build_status"], "RECORDED_JTAG_PAIR")
        self.assertEqual(candidate["expected_build_id"], "0x88FF40F6")

    def test_legacy_and_gui_paths_load_the_same_implementation(self):
        expected = (CANONICAL / "waveform_compiler/compiler.py").resolve()
        self.assertEqual(Path(probe(COMPATIBILITY)["source"]), expected)

    def test_legacy_and_gui_entrypoints_emit_identical_packets(self):
        self.assertEqual(probe(COMPATIBILITY)["hashes"], probe(CANONICAL)["hashes"])


if __name__ == "__main__":
    unittest.main()
