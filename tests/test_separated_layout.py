import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class SeparatedLayoutTest(unittest.TestCase):
    def test_project_entry_points_are_separated(self):
        for path in (
            'MATLAB/open_lab.m', 'MATLAB/paths.json',
            'MATLAB/app/+radarlab/open.m',
            'MATLAB/app/source/python/waveform_compiler/compiler.py',
            'FPGA/fpga/rtl/waveform_engine.sv',
            'FPGA/processor/src/waveform_server_main.c',
            'FPGA/tools/create_vivado_project.tcl',
            'FPGA/tools/build_processor.ps1',
        ):
            with self.subTest(path=path):
                self.assertTrue((ROOT / path).is_file(), path)
        self.assertFalse((ROOT / 'waveform_generator').exists())
