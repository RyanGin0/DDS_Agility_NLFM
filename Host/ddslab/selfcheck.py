"""Offline acceptance through public compiler entry points."""

import hashlib
from tempfile import NamedTemporaryFile
from .planning import compile_plan, defaults


def selfcheck(configuration):
    root = configuration.root
    rows = []
    for mode in ("CW", "LFM", "NLFM", "HOP"):
        cfg = defaults(root)
        cfg["mode"] = mode
        bundle = compile_plan(cfg, root)
        if not bundle["packet"]:
            raise ValueError(f"{mode} 编译没有生成有效载荷")
        rows.append(
            dict(
                mode=mode,
                bytes=len(bundle["packet"]),
                sha256=hashlib.sha256(bundle["packet"]).hexdigest(),
            )
        )
    folder = configuration.paths["data_dir"]
    folder.mkdir(parents=True, exist_ok=True)
    with NamedTemporaryFile(dir=folder) as f:
        f.write(b"DDS")
    return dict(
        status="OFFLINE_CHECK_PASS",
        hardware_accessed=False,
        firmware=configuration.selection[0],
        modes=rows,
    )
