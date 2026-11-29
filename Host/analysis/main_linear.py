"""Analyze the measured LFM record. Run from Host with uv run analysis/main_linear.py --help."""

import argparse
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ddslab.analysis import load_capture, lfm_phase_diff, lfm_stft


def main():
    parser = argparse.ArgumentParser(
        description="LFM linearity from measured phase differences and Kaiser STFT peaks."
    )
    parser.add_argument(
        "data_file", type=Path, help="Absolute path to raw_scope.mat or experiment.mat"
    )
    parser.add_argument(
        "--channel",
        type=int,
        help="Physical channel number, default is the captured signal channel",
    )
    parser.add_argument(
        "--fs", type=float, help="Sampling rate in Hz (default from scope record)"
    )
    parser.add_argument("--f0-ghz", type=float, default=6.5)
    parser.add_argument("--f1-ghz", type=float, default=11.5)
    parser.add_argument("--pulse-us", type=float, default=100.0)
    parser.add_argument("--interval", type=int, default=5000)
    parser.add_argument("--reference", choices=["fit", "ideal"], default="fit")
    parser.add_argument(
        "--extract",
        action="store_true",
        help="Locate and align a pulse within a padded record",
    )
    parser.add_argument("--plot", action="store_true")
    args = parser.parse_args()
    c = load_capture(args.data_file, args.channel)
    inputs = (
        c["voltage_v"],
        args.fs or c["sample_rate_hz"],
        args.f0_ghz * 1e9,
        (args.f1_ghz - args.f0_ghz) * 1e9,
        args.pulse_us * 1e-6,
    )
    options = dict(ref_line=args.reference, extract=args.extract)
    phase = lfm_phase_diff(*inputs, interval=args.interval, **options)
    spectral = lfm_stft(*inputs, **options)
    print(
        f"Phase-difference linearity = {phase[0]:.12g}\nSTFT peak linearity = {spectral[0]:.12g}"
    )
    if args.plot:
        from matplotlib import pyplot as plt

        fig, axes = plt.subplots(2, 1)
        for ax, (lin, e, t), method in zip(
            axes, (phase, spectral), ("Phase difference", "STFT")
        ):
            ax.plot(t * 1e6, e)
            ax.set(
                title=f"{method}, linearity = {lin:.5g}",
                xlabel="Time (µs)",
                ylabel="Residual (Hz)",
            )
        fig.tight_layout()
        plt.show()


if __name__ == "__main__":
    main()
