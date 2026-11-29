"""Own one operator session and the verified pre-load / output / capture sequence."""

from __future__ import annotations

from copy import deepcopy
from functools import wraps
from contextlib import contextmanager
import hashlib
import json
import threading
import time
from uuid import uuid4

from .config import scope_profile


def exclusive(method):
    @wraps(method)
    def call(self, *args, **kwargs):
        if not self._worker.acquire(blocking=False):
            raise ValueError("已有操作正在进行")
        try:
            return method(self, *args, **kwargs)
        finally:
            self._worker.release()

    return call


def capture_channels(c):
    channels = [c["scope_signal_channel"]]
    if c["scope_trigger_source"] != "AUX":
        channels.append(c["scope_trigger_channel"])
    if c["scope_capture_ch2"]:
        channels.append(c["scope_monitor_channel"])
    return list(dict.fromkeys(channels))


def scope_settings(c):
    signal = c["scope_signal_channel"]
    active = capture_channels(c)
    by_id = {r["channel"]: dict(r) for r in c["scope_channel_settings"]}
    by_id[signal] = dict(
        channel=signal,
        display=True,
        scale_v=c["scope_scale_v"],
        offset_v=c["scope_offset_v"],
        coupling=c["scope_impedance"],
    )
    for channel in range(1, c["scope_channel_count"] + 1):
        row = by_id.setdefault(
            channel,
            dict(
                channel=channel, display=False, scale_v=0.2, offset_v=0, coupling="DC50"
            ),
        )
        if channel in active:
            row["display"] = True
    trigger = dict(
        source="AUX"
        if c["scope_trigger_source"] == "AUX"
        else f"CHANnel{c['scope_trigger_channel']}",
        slope=c["scope_trigger_slope"],
        level_v=c["scope_level_v"],
        sweep=c["scope_trigger_sweep"],
    )
    if c["scope_trigger_hysteresis"]:
        trigger["hysteresis"] = c["scope_trigger_hysteresis"]
    return dict(
        timebase_scale_s=c["scope_range_s"] / 10,
        timebase_position_s=c["scope_position_s"],
        sample_rate_hz=c["scope_sample_rate_hz"],
        acquire_points="AUTO" if c["scope_auto_points"] else c["scope_points"],
        trigger=trigger,
        channels=[by_id[i] for i in sorted(by_id)],
        raw_acquisition=True,
    )


class Session:
    def __init__(self, settings, fpga_factory=None, scope_factory=None, *, mock=False):
        from .devices import FpgaAdapter, ScopeAdapter

        self.settings = settings
        self.config = settings.experiment()
        self._fpga_factory = fpga_factory or FpgaAdapter
        self._scope_factory = scope_factory or ScopeAdapter
        self.mock = mock or fpga_factory is not None or scope_factory is not None
        self._worker = threading.RLock()
        self._generation = 0
        self.fpga = self.scope = self.bundle = None
        self.loaded = False
        self.output = "UNKNOWN"
        self.contacted = False
        self.capture = self.analysis = self.folder = None
        self.transaction = None
        self._acquiring = False
        self.history = []
        self.log_file = settings.paths.get("log_dir", settings.root / "app/logs") / (
            "session_" + uuid4().hex + ".log"
        )
        self.receipts = {}

    def note(self, message):
        self.history.append(f"{time.strftime('%H:%M:%S')}  {message}")
        self.history = self.history[-1000:]
        try:
            self.log_file.parent.mkdir(parents=True, exist_ok=True)
            with self.log_file.open("a", encoding="utf-8") as f:
                f.write(self.history[-1] + "\n")
        except OSError:
            pass  # A full disk must never prevent the operator from stopping output.

    def _check(self, generation):
        if self._generation != generation:
            raise ValueError("操作已被停止")

    def _current(self, *, verify_model=True):
        if self.settings.firmware_identity() != self.settings.selection:
            self.loaded = False
            raise ValueError("固件配置已在外部修改，请重开界面")
        if (
            verify_model
            and self.bundle
            and self.bundle.get("compensation_model_sha256")
        ):
            from pathlib import Path

            path = Path(self.bundle["settings"]["quality_file"])
            current_hash = None
            if path.is_file():
                with path.open("rb") as stream:
                    current_hash = hashlib.file_digest(stream, "sha256").hexdigest()
            if current_hash != self.bundle["compensation_model_sha256"].lower():
                self.loaded = False
                raise ValueError("补偿模型已更改，请重新预览")

    def _editable(self):
        if self.output == "RUNNING" or self.contacted and self.output == "UNKNOWN":
            raise ValueError("须先确认 FPGA 停止")

    @exclusive
    def edit(self, config):
        if not isinstance(config, dict) or config.get("mode") not in (
            "CW",
            "LFM",
            "NLFM",
            "HOP",
        ):
            raise ValueError("未知波形模式")
        candidate = deepcopy(config)
        candidate.update(
            scope_profile({k: v for k, v in config.items() if k.startswith("scope_")})
        )
        candidate["expected_build_id"] = self.settings.selection[1]
        changes = {
            k
            for k in set(candidate) | set(self.config)
            if candidate.get(k) != self.config.get(k)
        }
        if not changes:
            return
        if any(not k.startswith("scope_") for k in changes):
            self._editable()
        if any(
            candidate.get(k) != self.config.get(k)
            for k in ("fpga_host", "fpga_port", "fpga_timeout_s", "fpga_driver")
        ):
            self.disconnect("fpga")
        if any(
            candidate.get(k) != self.config.get(k)
            for k in (
                "scope_host",
                "scope_port",
                "scope_model",
                "scope_serial",
                "scope_signal_channel",
                "scope_timeout_s",
                "scope_channel_count",
                "scope_driver",
                "scope_clip_query",
                "scope_bandwidth_query",
                "scope_input_modes",
                "scope_nominal_bandwidth_hz",
                "scope_max_block_bytes",
            )
        ):
            self.disconnect("scope")
        if any(not k.startswith(("scope_", "fpga_")) for k in changes):
            self.loaded = False
            self.bundle = None
        self.config = candidate

    @exclusive
    def preview(self):
        from .planning import compile_plan, preview_config

        self._editable()
        self._current(verify_model=False)
        token = self._generation
        self.loaded = False
        self.bundle = None
        candidate = preview_config(self.config)
        result = compile_plan(candidate, self.settings.root)
        self._check(token)
        self.config = candidate
        self.bundle = result
        return result

    @exclusive
    def connect_fpga(self):
        self._current(verify_model=False)
        token = self._generation
        self.loaded = False
        if self.fpga is None:
            self.fpga = self._new_fpga()
        self.output = "UNKNOWN"
        r = self.fpga.connect()
        self._check(token)
        self.contacted = True
        self._accept(r)
        return r

    def _new_fpga(self):
        self.settings.require_instruments()
        c = self.config
        return self._fpga_factory(
            c["fpga_host"],
            int(c["fpga_port"]),
            self.settings.selection[1],
            timeout=c["fpga_timeout_s"],
        )

    @contextmanager
    def _scope_operation(self):
        adapter = self.scope
        if adapter is None:
            raise ValueError("请先连接示波器")
        try:
            yield adapter
        finally:
            if not adapter.connected and self.scope is adapter:
                self.scope = None
                self.receipts.pop("scope", None)
                self.receipts.pop("scope_settings", None)

    @exclusive
    def connect_scope(self):
        self.settings.require_instruments()
        c = self.config
        if self.scope:
            self.scope.disconnect()
        self.scope = self._scope_factory(
            c["scope_host"],
            int(c["scope_port"]),
            c["scope_model"],
            c["scope_serial"],
            timeout=c["scope_timeout_s"],
            signal_channel=int(c["scope_signal_channel"]),
            max_block_bytes=int(c["scope_max_block_bytes"]),
            profile=c,
        )
        try:
            self.receipts["scope"] = self.scope.connect()
        except Exception:
            self.scope.disconnect()
            self.scope = None
            raise
        return self.receipts["scope"]

    @exclusive
    def connect_all(self):
        failures = []
        for label, connect in (
            ("FPGA", self.connect_fpga),
            ("示波器", self.connect_scope),
        ):
            try:
                connect()
            except Exception as e:
                failures.append(f"{label} {e}")
        if failures:
            raise ValueError("\n".join(failures))
        return self.receipts

    @exclusive
    def disconnect(self, device):
        adapter = getattr(self, device)
        if adapter:
            adapter.disconnect()
        setattr(self, device, None)
        if device == "fpga":
            self.contacted = self.contacted and self.output != "STOPPED"
            self.loaded = False
            self.output = "UNKNOWN"
        self.receipts.pop(device, None)

    def _accept(self, receipt):
        st = receipt["status"]
        running = st.get("hardware_running", st.get("running", st.get("effective")))
        if (
            st.get("hardware_fault") not in (False, 0)
            or running not in (True, False, 0, 1)
            or receipt.get("unknown_outcome")
        ):
            self.output = "UNKNOWN"
            self.loaded = False
            raise ValueError("设备状态未确认或报告故障")
        self.output = "RUNNING" if running else "STOPPED"
        self.receipts["fpga"] = receipt

    @exclusive
    def status(self):
        if not self.fpga:
            raise ValueError("请先连接 FPGA")
        token = self._generation
        try:
            r = self.fpga.status()
            self._check(token)
            self._accept(r)
        except Exception:
            if token == self._generation:
                self.output = "UNKNOWN"
                self.loaded = False
            raise
        if not r["status"].get("preloaded"):
            self.loaded = False
        return r

    @exclusive
    def preload(self):
        self._current()
        if self.output != "STOPPED" or not self.fpga or self.bundle is None:
            raise ValueError("须确认 FPGA 已停止并生成当前配置的预览")
        token = self._generation
        self.loaded = False
        b = self.bundle
        zones = b["cfg"].get("dac", {}).get("nyquist", [1, 1])
        try:
            if self.config["mode"] == "HOP":
                r = b["report"]
                response = self.fpga.preload_hop(
                    r["begin_command"],
                    r["point_commands"],
                    r["codes"],
                    r["neutral_packet"],
                    zones,
                )
            else:
                response = self.fpga.preload(b["packet"], zones)
            self._check(token)
            self._accept(response)
            if self.output != "STOPPED" or response["status"].get("preloaded") != 1:
                raise ValueError("设备未确认预加载")
            self.loaded = True
        except Exception:
            if token == self._generation:
                self.output = "UNKNOWN"
            raise
        return response

    @exclusive
    def start(self):
        self._current()
        if not self.loaded or self.output != "STOPPED":
            raise ValueError("请先预加载当前波形")
        token = self._generation
        try:
            self.output = "START_REQUESTED"
            r = self.fpga.start()
            self._check(token)
            self._accept(r)
            if self.output != "RUNNING":
                raise ValueError("设备未确认输出已启动")
        except Exception:
            if token == self._generation:
                self.output = "UNKNOWN"
                self.loaded = False
            raise
        return r

    def stop(self):
        self._generation += 1
        self.loaded = False
        if self.fpga is None:
            self.fpga = self._new_fpga()
        self.contacted = True
        try:
            self._accept(self.fpga.stop())
            if self.output != "STOPPED":
                raise ValueError("停止未获回读确认")
        except Exception:
            self.output = "UNKNOWN"
            raise
        finally:
            if self._acquiring and self.scope is not None:
                try:
                    self.scope.cancel()
                except Exception as exc:
                    self.note(f"示波器取消失败 {exc}")
        return self.receipts["fpga"]

    @exclusive
    def scope_io(self, apply=False):
        with self._scope_operation() as adapter:
            s = (
                adapter.apply(scope_settings(self.config))
                if apply
                else adapter.read_settings()
            )
        s = s.get("settings", s)
        c = dict(self.config)
        channel = next(
            r for r in s["channels"] if r["channel"] == c["scope_signal_channel"]
        )
        source = s["trigger"]["source"].upper()
        c.update(
            scope_range_s=10 * s["timebase_scale_s"],
            scope_position_s=s["timebase_position_s"],
            scope_sample_rate_hz=s["sample_rate_hz"],
            scope_points=s["acquire_points"],
            scope_auto_points=s["acquire_points_auto"],
            scope_channel_settings=[r for r in s["channels"] if r != channel],
            scope_scale_v=channel["scale_v"],
            scope_offset_v=channel["offset_v"],
            scope_impedance=channel["coupling"],
            scope_trigger_source="AUX" if source == "AUX" else "CHANNEL",
            scope_level_v=s["trigger"]["level_v"],
        )
        if source != "AUX":
            c["scope_trigger_channel"] = int("".join(filter(str.isdigit, source)))
        for short, options in (
            ("slope", ("POSitive", "NEGative", "EITHer")),
            ("sweep", ("TRIGgered", "AUTO")),
            ("hysteresis", ("NORMal", "HSENsitivity")),
        ):
            if short in s["trigger"]:
                actual = s["trigger"][short].upper()
                c["scope_trigger_" + short] = next(
                    k
                    for k in options
                    if k.upper().startswith(actual) or actual.startswith(k.upper()[:3])
                )
        self.config = c
        self.receipts["scope_settings"] = s
        return s

    @exclusive
    def acquire(self, name, with_output=False):
        from .analysis import CaptureStore, measurement_config, integrity

        if (
            not self.scope
            or with_output
            and not (self.loaded and self.output == "STOPPED")
        ):
            raise ValueError("采集所需连接或预加载未就绪")
        if with_output:
            self._current()
        token = self._generation
        ident = uuid4().hex
        self.capture = self.analysis = self.folder = None
        store = CaptureStore(mock=self.mock)
        self.folder, _ = store.new_folder(
            self.settings.paths["data_dir"], name, self.config["mode"]
        )
        self.transaction = dict(
            capture_name=name,
            capture_id=ident,
            state="PREPARING",
            config=deepcopy(self.config),
            mock=self.mock,
            error="",
        )
        started = False
        self._acquiring = True
        adapter = self.scope
        try:
            if with_output:
                self.scope_io(apply=True)
                self._check(token)
                self.scope.arm(ident)
                self._check(token)
                started = True
                self.start()
                deadline = time.monotonic() + float(self.config["scope_timeout_s"])
                while not self.scope.is_complete():
                    self._check(token)
                    if time.monotonic() >= deadline:
                        raise TimeoutError("等待本次触发超时")
                    time.sleep(0.03)
                self._check(token)
                if self.config["mode"] == "HOP":
                    self.receipts["fpga_after_capture"] = self.status()
                self._accept(self.fpga.stop())
                if self.output != "STOPPED":
                    raise ValueError("采集结束后的停止未确认")
                started = False
                raw = self.scope.read_fresh(self.folder, capture_channels(self.config))
            else:
                raw = adapter.read_current(
                    self.folder, ident, capture_channels(self.config)
                )
            self._check(token)
            if (
                raw.get("capture_id") != ident
                or raw.get("download_verified") != True
                or with_output
                and raw.get("completion_verified") != True
            ):
                raise ValueError("采集身份或完成标记不匹配")
            reference = measurement_config(
                self.config,
                self.bundle if with_output else None,
                self.settings.firmware,
            )
            if not with_output:
                raw["acquisition_origin"] = "existing_scope_record"
            cfg_bytes = json.dumps(
                self.config, ensure_ascii=False, sort_keys=True, default=str
            ).encode()
            raw.update(
                config=deepcopy(self.config),
                capture_name=name,
                config_digest=hashlib.sha256(cfg_bytes).hexdigest(),
                compiled=self.bundle if with_output else None,
                hardware_receipt=deepcopy(self.receipts),
                measurement_config=reference,
            )
            from .analysis import hop_triggers

            raw["measurement_config"] = hop_triggers(raw, reference)
            raw["integrity"] = integrity(raw, raw["measurement_config"])
            self.capture = raw
            self.transaction["state"] = (
                "COMPLETE" if raw["integrity"].get("complete") else "PARTIAL"
            )
            if not raw["integrity"]["valid"]:
                self.transaction["state"] = "FAILED"
        except Exception as e:
            self.transaction.update(state="FAILED", error=str(e))
            if with_output:
                try:
                    if started and token == self._generation:
                        self.stop()
                finally:
                    if token == self._generation:
                        adapter.cancel()
            raise
        finally:
            self._acquiring = False
            if not adapter.connected:
                self.scope = None
                self.receipts.pop("scope", None)
                self.receipts.pop("scope_settings", None)
            self.transaction["config"] = deepcopy(self.config)
            self.save()
        return self.capture

    @exclusive
    def analyze(self, origin=None):
        from .analysis import analyze

        if not self.capture or not self.capture.get("integrity", {}).get("valid"):
            raise ValueError("没有有效的采集记录")
        cfg = dict(self.capture["measurement_config"])
        if origin is not None:
            cfg.update(pulse_start_s=float(origin), analysis_origin_explicit=True)
        self.analysis = analyze(self.capture, cfg)
        return self.analysis

    @exclusive
    def save(self):
        from .analysis import CaptureStore

        if not self.folder or not self.transaction:
            raise ValueError("没有可保存的采集事务")
        CaptureStore(mock=self.mock).save(
            self.folder, self.transaction, self.capture, self.analysis, self.history
        )
        return self.folder
