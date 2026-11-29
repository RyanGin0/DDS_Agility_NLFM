"""Resolve portable experiment paths and the selected instrument profiles."""

from __future__ import annotations

from copy import deepcopy
import json
import math
import os
from pathlib import Path
from tempfile import NamedTemporaryFile


def read_json(path):
    with Path(path).open(encoding="utf-8-sig") as stream:
        return json.load(stream)


def save_json(path, value):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    with NamedTemporaryFile(
        "w", dir=path.parent, encoding="utf-8", delete=False
    ) as stream:
        tmp = Path(stream.name)
        try:
            json.dump(value, stream, ensure_ascii=False, indent=2, allow_nan=False)
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        except BaseException:
            stream.close()
            tmp.unlink(missing_ok=True)
            raise
    try:
        os.replace(tmp, path)
    finally:
        tmp.unlink(missing_ok=True)


def scope_profile(settings):
    model = settings["scope_model"].upper()
    from .devices.scpi import descriptor

    count, nominal, modes, clip, bandwidth = descriptor(model, settings)
    signal = int(settings.get("scope_signal_channel", 1))
    result = dict(
        scope_driver="keysight_infiniium",
        scope_model=model,
        scope_channel_count=count,
        scope_nominal_bandwidth_hz=nominal,
        scope_input_modes=",".join(modes),
        scope_clip_query=clip,
        scope_bandwidth_query=bandwidth,
        scope_signal_channel=signal,
        scope_monitor_channel=min(2, count),
        scope_trigger_source="AUX" if model == "DSOZ592A" else "CHANNEL",
        scope_trigger_channel=min(4, count),
        scope_auto_points=True,
        scope_port=5025,
        scope_serial="",
        scope_timeout_s=20,
        scope_capture_ch2=False,
        scope_reference_plane="direct_dac",
        scope_sample_rate_hz=40e9 if model == "DSOZ592A" else 16e9,
        scope_range_s=200e-6,
        scope_position_s=80e-6,
        scope_scale_v=0.05,
        scope_offset_v=0,
        scope_impedance="DC50",
        scope_attenuation=1,
        scope_trigger_slope="NEGative",
        scope_trigger_sweep="TRIGgered",
        scope_trigger_hysteresis="",
        scope_level_v=-0.019,
        scope_max_block_bytes=256 * 1024**2,
        scope_channel_settings=[
            dict(
                channel=i,
                display=i == 4,
                scale_v=0.2 if i % 2 == 0 else 1.0,
                offset_v=0,
                coupling="DC50",
            )
            for i in range(1, count + 1)
            if i != signal
        ],
    )
    result.update(settings)
    if not result.get("scope_host") or not 0 < int(result["scope_port"]) < 65536:
        raise ValueError("示波器地址或端口无效")
    for key in (
        "scope_range_s",
        "scope_sample_rate_hz",
        "scope_scale_v",
        "scope_timeout_s",
    ):
        if not math.isfinite(result[key]) or result[key] <= 0:
            raise ValueError(f"{key} 必须为正数")
    result.setdefault(
        "scope_points",
        max(128, round(result["scope_range_s"] * result["scope_sample_rate_hz"])),
    )
    for key in (
        "scope_signal_channel",
        "scope_monitor_channel",
        "scope_trigger_channel",
    ):
        if result[key] not in range(1, count + 1):
            raise ValueError(f"{key} 超出 {model} 通道范围")
    if result["scope_capture_ch2"] and signal == result["scope_monitor_channel"]:
        raise ValueError("辅助通道与主通道相同")
    if result["scope_trigger_source"] not in {"AUX", "CHANNEL"} or result[
        "scope_reference_plane"
    ] not in {"direct_dac", "chassis_rf"}:
        raise ValueError("触发源或测量平面无效")
    return result


class Configuration:
    def __init__(self, root):
        self.root = Path(root).resolve()
        manifest = read_json(self.root / "paths.json")
        if manifest["schema_version"] != 1 or manifest["relative_to"] != "project_root":
            raise ValueError("未知的路径配置格式")
        self.paths = {
            k: (self.root / v).resolve() for k, v in manifest["paths"].items()
        }
        from .planning import load_capabilities

        self.firmware = load_capabilities(self.root)
        self.selection = (
            self.firmware["selected_firmware"],
            self.firmware["expected_build_id"],
        )
        self.known_builds = {v.upper() for v in self.firmware["compatible_build_ids"]}
        self.instrument_error = ""
        self.instrument_path = self.paths["instruments_config_file"]
        self.instrument_source = (
            self.instrument_path.read_bytes()
            if self.instrument_path.is_file()
            else None
        )
        try:
            if self.instrument_source is None:
                raise ValueError(f"找不到 {self.instrument_path.name}")
            self.instruments = json.loads(self.instrument_source.decode("utf-8-sig"))
            self.with_instruments({})
        except (AttributeError, KeyError, TypeError, ValueError) as exc:
            self.instrument_error = (
                f"仪器配置无效，请修正 {self.instrument_path.name}。{exc}"
            )
            self.instruments = {
                "schema_version": 1,
                "active": {"fpga": "FPGA", "scope": "UXR0134A"},
                "profiles": {
                    "fpga": [
                        {
                            "id": "FPGA",
                            "settings": {
                                "fpga_host": "",
                                "fpga_port": 5001,
                                "fpga_timeout_s": 5,
                            },
                        }
                    ],
                    "scope": [
                        {
                            "id": model,
                            "settings": {"scope_model": model, "scope_host": ""},
                        }
                        for model in ("UXR0134A", "DSOZ592A")
                    ],
                },
            }

        self.default_error = ""
        self.default_path = self.paths["user_config_file"]
        self.default_record = {}
        if self.default_path.is_file():
            try:
                record = read_json(self.default_path)
                self.decode_experiment(record)
                self.default_record = record
            except (AttributeError, KeyError, TypeError, ValueError) as exc:
                self.default_error = f"默认实验配置未载入。{exc}"

    def default_file_matches(self, record):
        if not self.default_path.is_file():
            return not record and not self.default_error
        try:
            return read_json(self.default_path) == record and not self.default_error
        except (ValueError, OSError):
            return False

    def require_instruments(self):
        if self.instrument_error:
            raise ValueError(self.instrument_error)

    def instrument_file_is_current(self):
        current = (
            self.instrument_path.read_bytes()
            if self.instrument_path.is_file()
            else None
        )
        return current == self.instrument_source

    def save_instruments(self, document):
        if not self.instrument_file_is_current():
            raise ValueError("仪器 JSON 已被外部修改，请重开界面后编辑")
        self.with_instruments({}, document)
        save_json(self.instrument_path, document)
        self.instrument_source = self.instrument_path.read_bytes()
        self.instruments = document
        self.instrument_error = ""

    def firmware_identity(self):
        from .planning import load_capabilities

        cap = load_capabilities(self.root)
        return cap["selected_firmware"], cap["expected_build_id"]

    def experiment(self, path=None):
        if path is None and not self.default_record:
            from .planning import defaults

            config = defaults(self.root)
            template = self.paths.get("waveform_defaults_file")
            if template is not None:
                config.update(read_json(template))
            return self.with_instruments(config)
        return self.decode_experiment(
            self.default_record if path is None else read_json(path)
        )

    def decode_experiment(self, record):
        if record.get("schema") != 1 or not isinstance(record.get("config"), dict):
            raise ValueError("实验配置缺少 schema=1 或 config")
        if (
            "compatible_build" in record
            and record["compatible_build"].upper() not in self.known_builds
        ):
            raise ValueError("实验配置所需的固件未登记")
        from .planning import upgrade

        return self.with_instruments(upgrade(record["config"]))

    def with_instruments(self, config, document=None):
        if document is None and self.instrument_error:
            # Offline display only. All initial device operations require valid profiles.
            settings = scope_profile(
                {"scope_model": "UXR0134A", "scope_host": "offline.invalid"}
            )
            settings.update(
                fpga_host="offline.invalid",
                fpga_port=5001,
                fpga_timeout_s=5,
                expected_build_id=self.selection[1],
            )
            return {**config, **settings}
        doc = self.instruments if document is None else document
        if doc.get("schema_version") != 1:
            raise ValueError("仪器预设格式不受支持")
        result = dict(config)
        for kind in ("fpga", "scope"):
            rows = doc["profiles"][kind]
            if isinstance(rows, dict):
                rows = [rows]
            by_id = {row["id"]: row["settings"] for row in rows}
            if len(by_id) != len(rows) or doc["active"][kind] not in by_id:
                raise ValueError(f"{kind} 预设 ID 重复或未登记")
            settings = by_id[doc["active"][kind]]
            if kind == "scope":
                settings = scope_profile(settings)
            elif (
                not settings.get("fpga_host")
                or not 0 < int(settings["fpga_port"]) <= 65535
            ):
                raise ValueError("FPGA 地址或端口无效")
            result.update(settings)
        result["expected_build_id"] = self.selection[1]
        return result

    def persist_active_settings(self, config):
        """Update only the selected profiles; preserve an operator's concurrent file edits."""
        if self.instrument_error or not self.instrument_file_is_current():
            return False
        doc = deepcopy(self.instruments)
        for kind in ("scope", "fpga"):
            rows = doc["profiles"][kind]
            if isinstance(rows, dict):
                rows = [rows]
            selected = next(row for row in rows if row["id"] == doc["active"][kind])
            old = selected["settings"]
            baseline = scope_profile(old) if kind == "scope" else old
            for key, value in config.items():
                if key.startswith(kind + "_") and value != baseline.get(key):
                    old[key] = value
        if doc != self.instruments:
            self.save_instruments(doc)
        return True

    def save_experiment(self, path, config, ui=None):
        save_json(
            path,
            dict(
                schema=1,
                config=config,
                compatible_build=self.selection[1],
                ui_state=ui or {},
            ),
        )

    def set_data_root(self, directory):
        directory = Path(directory).resolve()
        if not directory.is_dir():
            raise ValueError("请选择有效的数据目录")
        path = self.root / "paths.json"
        doc = read_json(path)
        doc["paths"]["data_dir"] = str(directory)
        save_json(path, doc)
        self.paths["data_dir"] = directory
