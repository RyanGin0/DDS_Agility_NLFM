"""Calculate aligned NLFM R² for a single measured pulse."""

import argparse
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ddslab.analysis import load_capture, nlfm_similarity


def main():
    parser = argparse.ArgumentParser(
        description="Measured quadratic NLFM ridge vs ideal reference, time translation only."
    )
    parser.add_argument(
        "data_file", type=Path, help="Path to raw_scope.mat or experiment.mat"
    )
    parser.add_argument("--channel", type=int)
    parser.add_argument(
        "--fs", type=float, help="Sample rate in Hz (default from capture)"
    )
    parser.add_argument("--f0-ghz", type=float, default=6.5)
    parser.add_argument("--f1-ghz", type=float, default=11.5)
    parser.add_argument("--pulse-us", type=float, default=100.0)
    parser.add_argument("--plot", action="store_true")
    args = parser.parse_args()
    c = load_capture(args.data_file, args.channel)
    r, info = nlfm_similarity(
        c["voltage_v"],
        args.fs or c["sample_rate_hz"],
        args.f0_ghz,
        args.f1_ghz,
        args.pulse_us,
    )
    print(
        f"NLFM R² = {r:.17g}\nTime coverage = {info['time_coverage']:.2%}\nFrequency coverage = {info['frequency_coverage']:.2%}"
    )
    if args.plot:
        from matplotlib import pyplot as plt

        fig, ax = plt.subplots()
        ax.plot(info["time_us"], info["measured_GHz"], ".", label="Measured")
        ax.plot(info["time_us"], info["reference_GHz"], label="Quadratic reference")
        ax.set(xlabel="Pulse time (µs)", ylabel="Frequency (GHz)")
        ax.legend()
        plt.show()


if __name__ == "__main__":
    main()
