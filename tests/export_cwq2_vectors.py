"""Regenerate the cross-language CWQ2 vectors offline."""

import argparse
import hashlib
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "Host"))
from ddslab.planning import cw_preview
from ddslab.devices.wire import cw_packet


def export(folder):
    args = dict(
        rf_GHz=[7, 8, 9, 11],
        codes=[1, 3, 2, 4],
        amplitude=0.5,
        phase_deg=[0, 90, 180, 270],
        hop_mode="sequence",
        random_seed=7,
    )
    plan = cw_preview(args)
    frames = [("query", [9]), ("begin", plan["begin_command"])]
    frames.extend((f"point_{i}", cmd) for i, cmd in enumerate(plan["point_commands"]))
    frames.extend(
        (f"code_{i}", [34, i, int(code) - 1]) for i, code in enumerate(plan["codes"])
    )
    frames.append(("seal", [35]))
    manifests = []
    folder.mkdir(parents=True, exist_ok=True)
    for i, (label, words) in enumerate(frames):
        epoch = int(i > 0)
        tx = 1001 + i
        name = f"host_cwq2_{label}.bin"
        packet = cw_packet(tx, epoch, [int(x) for x in words])
        (folder / name).write_bytes(packet)
        manifests.append(
            dict(
                file=name,
                bytes=len(packet),
                sha256=hashlib.sha256(packet).hexdigest(),
                command=int(words[0]),
                epoch=epoch,
                transaction_id=tx,
            )
        )
    (folder / "cwq2_manifest.json").write_text(
        json.dumps(
            dict(
                parameters=args,
                frames=manifests,
                hardware_accessed=False,
                note="Command frames only. Hardware LOAD also requires STOP, idle verification and neutral schema3 LOAD before BEGIN.",
            ),
            indent=2,
        ),
        encoding="utf-8",
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path, nargs="?", default=ROOT / "audit/vectors")
    export(parser.parse_args().output)
