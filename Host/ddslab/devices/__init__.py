"""Hardware adapters. Constructing an adapter never opens a connection."""

from .fpga import FpgaAdapter, UnknownOutcome
from .scope import ScopeAdapter

__all__ = ["FpgaAdapter", "ScopeAdapter", "UnknownOutcome"]
