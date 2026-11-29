"""Compatibility import path for the single compiler in Host.

FPGA regression tools historically add FPGA/python to sys.path.
Keep those callers working while sharing exactly the GUI compiler and parser.
This package never opens a device.
"""
from pathlib import Path

_implementation = Path(__file__).resolve().parents[3] / "Host/waveform_compiler"
if not (_implementation / "compiler.py").is_file():
    raise ImportError("Use the integrated repository checkout: Host is required")
__path__[:] = [str(_implementation)]
