#!/usr/bin/env python3
"""Check fresh verify_processor.py output covers every required offline case."""
import argparse
import json
from pathlib import Path
import sys


BASE_SUITES = {"hop_protocol", "hop_mailbox", "hop_tcp", "waveform_tcp", "boot_epoch",
               "tcp_stream", "tcp_lifecycle_receive", "tcp_lifecycle_sent_pending",
               "tcp_lifecycle_sent_flush", "tcp_lifecycle_poll"}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("report", type=Path)
    parser.add_argument("--vectors", type=Path, required=True)
    args = parser.parse_args()
    try:
        report = json.loads(args.report.read_text(encoding="utf-8"))
        schema = json.loads((args.vectors / "schema3_manifest.json").read_text(encoding="utf-8"))
        cwq2 = json.loads((args.vectors / "cwq2_manifest.json").read_text(encoding="utf-8"))["frames"]
        if len(schema) != 24 or len(cwq2) != 11:
            raise ValueError("expected 24 schema3 vectors and 11 CWQ2 vectors")
        vector_names = [Path(entry["file"]).stem for entry in [*schema, *cwq2]]
        expected = BASE_SUITES | set(vector_names)
        if len(expected) != 45:
            raise ValueError("vector suite names must be unique and distinct from native suites")
        if report["status"] != "PASS" or report["hardware"] != "NOT_RUN":
            raise ValueError("report must be PASS with hardware explicitly NOT_RUN")
        actual = report["suites"]
        if not isinstance(actual, list) or len(actual) != 45 or set(actual) != expected:
            raise ValueError("native coverage must contain all 45 unique required suites")
    except (OSError, ValueError, KeyError, TypeError) as error:
        print(f"CI FAIL: {error}", file=sys.stderr)
        return 1
    print("Native coverage: 45 required suites passed; hardware NOT_RUN.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
