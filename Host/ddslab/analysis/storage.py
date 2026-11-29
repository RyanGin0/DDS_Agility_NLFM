"""Capture transactions and readers for MATLAB v5/v7 and v7.3 records."""

from contextlib import contextmanager
from datetime import datetime
import json
import os
from pathlib import Path
import re
from tempfile import NamedTemporaryFile
from uuid import uuid4

import h5py
import numpy as np
from scipy.io import loadmat


def _read_hdf(node):
    if isinstance(node, h5py.Group):
        # MATLAB represents a struct array as parallel fields of references.
        # A scalar struct's cell-valued fields carry their own MATLAB_class.
        fields = list(node.items())
        if fields and all(
            isinstance(field, h5py.Dataset)
            and h5py.check_dtype(ref=field.dtype)
            and "MATLAB_class" not in field.attrs
            for _, field in fields
        ):
            refs = {key: field[()].ravel() for key, field in fields}
            return [
                {key: _read_hdf(node.file[values[i]]) for key, values in refs.items()}
                for i in range(len(next(iter(refs.values()))))
            ]
        return {k: _read_hdf(v) for k, v in node.items() if not k.startswith("#")}
    cls = node.attrs.get("MATLAB_class", b"")
    if node.attrs.get("MATLAB_empty", False):
        return [] if cls == b"cell" else np.empty(0)
    data = node[()].T
    if h5py.check_dtype(ref=node.dtype):
        if cls == b"cell" and data.ndim == 2 and min(data.shape) > 1:
            return [[_read_hdf(node.file[r]) for r in row] for row in data]
        values = [
            _read_hdf(node.file[r]) if r else None for r in np.ravel(data, order="F")
        ]
        return values if cls == b"cell" or len(values) != 1 else values[0]
    if cls == b"char":
        return np.asarray(data, dtype="<u2").tobytes().decode("utf-16le")
    if cls == b"logical":
        data = data.astype(bool)
    return data.item() if data.size == 1 else data.squeeze()


def load_capture(path, channel=None):
    """Read a transaction's primary waveform or select an acquired scope channel by number."""
    path = Path(path)
    if h5py.is_hdf5(path):
        with h5py.File(path) as mat:
            c = _read_hdf(mat["capture"])
    else:
        c = loadmat(path, simplify_cells=True, variable_names=["capture"])["capture"]
    if not isinstance(c, dict):
        raise ValueError("capture must be a MATLAB scalar struct")
    if channel is None and "voltage_v" in c and "time_s" in c:
        return c
    metadata = c.get("metadata", c)
    channels = metadata.get("channels", [])
    if isinstance(channels, dict):
        channels = [channels]
    item = next(
        (v for v in channels if channel is None or v.get("channel") == channel), None
    )
    if item is None:
        raise ValueError(f"requested channel {channel} is absent from {path}")
    return {
        **c,
        **item,
        "sample_rate_hz": 1 / item["axis_interval_s"],
        "signal_channel": item["channel"],
        "metadata": metadata,
        "capture_id": c.get("capture_id", path.stem),
        "source": c.get("source", "IMPORTED_SCOPE"),
        "raw_file": str(path),
    }


@contextmanager
def staged(path):
    with NamedTemporaryFile(dir=path.parent, delete=False, suffix=path.suffix) as f:
        tmp = Path(f.name)
    try:
        yield tmp
        os.replace(tmp, path)
    finally:
        tmp.unlink(missing_ok=True)


def _json(v):
    if isinstance(v, np.ndarray):
        return _json(v.tolist())
    if isinstance(v, np.generic):
        return _json(v.item())
    if isinstance(v, float) and not np.isfinite(v):
        return None
    if isinstance(v, dict):
        return {k: _json(n) for k, n in v.items()}
    if isinstance(v, (tuple, list)):
        return [_json(n) for n in v]
    if isinstance(v, Path):
        return str(v)
    return v


def _json_write(path, value):
    with staged(path) as tmp:
        tmp.write_text(
            json.dumps(_json(value), ensure_ascii=False, allow_nan=False, indent=2),
            encoding="utf-8",
        )


def _mat(v, key="", parent=""):
    if v is None:
        return np.empty(0)
    if isinstance(v, dict):
        return {k: _mat(n, k, key) for k, n in v.items()}
    if key == "compensation_channels":
        table = np.asarray(v, dtype=object)
        if table.shape == (22,):
            table = table.reshape(2, 11, order="F")
        if table.shape != (2, 11):
            raise ValueError(
                "compensation_channels must contain two rows of eleven fields"
            )
        return table
    if isinstance(v, (list, tuple)):
        if (
            v
            and all(isinstance(n, dict) for n in v)
            and (
                key
                in {"ch", "profiles", "scope_channel_settings", "unavailable_channels"}
                or (key == "segments" and parent == "profiles")
            )
        ):
            names = list(dict.fromkeys(name for item in v for name in item))
            records = np.empty((1, len(v)), dtype=[(name, object) for name in names])
            for i, item in enumerate(v):
                records[0, i] = tuple(_mat(item.get(name), name, key) for name in names)
            return records
        if any(isinstance(n, dict) for n in v):
            cells = np.empty((1, len(v)), dtype=object)
            for i, n in enumerate(v):
                cells[0, i] = _mat(n, key, parent)
            return cells
        if v and all(isinstance(n, str) for n in v):
            return np.asarray(v, dtype=object).reshape(1, -1)
        return np.asarray(v)
    if isinstance(v, bytes):
        return np.frombuffer(v, "u1").reshape(-1, 1)
    if isinstance(v, np.ndarray) and v.ndim == 1:
        return v.reshape(-1, 1)
    if isinstance(v, Path):
        return str(v)
    return v


def save_mat(path, **variables):
    import hdf5storage

    with staged(Path(path)) as tmp:
        hdf5storage.savemat(
            str(tmp),
            _mat(variables),
            format="7.3",
            # MATLAB text is a char row. Numeric sample vectors are explicitly
            # made columns above; this option otherwise transposes every string.
            oned_as="row",
            store_python_metadata=False,
            action_for_matlab_incompatible="error",
            truncate_existing=True,
        )


class CaptureStore:
    files = (
        "experiment.mat",
        "raw_scope.mat",
        "config.json",
        "transaction.json",
        "analysis.json",
        "operations.log",
        "capture.png",
        "analysis.png",
        "stft.png",
        "residual.png",
        "spectrum.png",
    )

    def __init__(self, mock=False):
        self.mock = mock

    def new_folder(self, root, name, mode):
        if mode not in ("CW", "NLFM", "LFM", "HOP"):
            raise ValueError("unknown acquisition mode")
        root = Path(root).resolve()
        name = (
            re.sub(r'[<>:"/\\|?*\x00-\x1f]', "_", name)
            .strip()
            .rstrip(". ")[:60]
            .rstrip(". ")
        )
        name = name or (datetime.now().strftime("%Y%m%d_%H%M%S_%f") + "_" + mode)
        if name.lower() == ".previous" or re.match(
            r"^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])($|\.)", name, re.I
        ):
            raise ValueError("reserved capture directory")
        folder = (root / name).resolve()
        if folder.parent != root:
            raise ValueError("capture directory escapes data root")
        folder.mkdir(exist_ok=True, parents=True)
        if self.mock and any(folder.iterdir()):
            receipt = folder / "transaction.json"
            if (
                not receipt.is_file()
                or json.loads(receipt.read_text(encoding="utf-8")).get("mock")
                is not True
            ):
                raise ValueError(
                    "cannot overwrite a real or unclassified acquisition with mock data"
                )
        files = [n for n in self.files if (folder / n).is_file()]
        archive = None
        if files:
            previous = (folder / ".previous").resolve()
            if previous.parent != folder:
                raise ValueError("archive escapes capture directory")
            archive = previous / uuid4().hex
            archive.mkdir(parents=True)
            moved = []
            try:
                for n in files:
                    (folder / n).rename(archive / n)
                    moved.append(n)
            except OSError:
                for n in reversed(moved):
                    (archive / n).rename(folder / n)
                raise
        return folder, archive

    def save(self, folder, record, capture, analysis, log):
        folder = Path(folder)
        receipt = folder / "transaction.json"
        state = {**record, "persistence_error": "", "persistence_state": "writing"}
        _json_write(receipt, state)
        try:
            if capture:
                save_mat(folder / "experiment.mat", capture=capture, analysis=analysis)
                _json_write(folder / "config.json", capture.get("config", {}))
                _json_write(folder / "analysis.json", analysis)
            with staged(folder / "operations.log") as tmp:
                tmp.write_text("".join(f"{line}\n" for line in log), encoding="utf-8")
            _json_write(
                receipt,
                {
                    **state,
                    "persistence_state": "complete",
                    "saved_at": datetime.now().isoformat(),
                },
            )
        except Exception as exc:
            _json_write(
                receipt,
                {**state, "persistence_state": "failed", "persistence_error": str(exc)},
            )
            raise
