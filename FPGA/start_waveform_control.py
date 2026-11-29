"""Open the desktop host from the FPGA tree using the project environment."""

from pathlib import Path
import subprocess
import sys

if __name__ == "__main__":
    host = Path(__file__).resolve().parents[1] / "Host"
    sys.exit(
        subprocess.call(
            [
                "uv",
                "run",
                "--project",
                str(host),
                "--locked",
                "--managed-python",
                "--no-python-downloads",
                "--python",
                "3.12",
                "python",
                str(host / "open_lab.py"),
                *sys.argv[1:],
            ]
        )
    )
