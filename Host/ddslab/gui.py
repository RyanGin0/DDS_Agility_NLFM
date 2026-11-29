"""Desktop operator interface. All instrument I/O runs outside the Tk event loop."""

from copy import deepcopy
import json
from queue import Empty, Queue
from threading import Thread
import time
import tkinter as tk
from tkinter import filedialog, messagebox, ttk

import numpy as np
from matplotlib.backends.backend_tkagg import FigureCanvasTkAgg
from matplotlib.figure import Figure

from .config import read_json
from .planning import defaults, map_comp_rf, regenerate_hop, sync_lfm


BASIC = [
    ("mode", "波形", ("CW", "LFM", "NLFM", "HOP")),
    ("frequency_input", "频率输入", ("DAC", "RF")),
    ("f0_hz", "起始 / CW (GHz)", 1e9),
    ("f1_hz", "终止 (GHz)", 1e9),
    ("pulse_s", "脉宽 (µs)", 1e-6),
    ("pri_s", "重复周期 (µs)", 1e-6),
    ("amplitude", "相对幅度", 1),
    ("phase_deg", "初相 (°)", 1),
]
COMP = [
    ("compensation_enabled", "启用 LFM 补偿", bool),
    ("comp_rf_auto", "自动分配两路", bool),
    ("stitch_start_mhz", "RF 起频 (GHz)", 1000),
    ("stitch_stop_mhz", "RF 止频 (GHz)", 1000),
    ("comp_rf_duration_s", "RF 总脉宽 (µs)", 1e-6),
    ("h_boundary_policy", "模型边界", ("hold", "strict")),
    ("quality_file", "补偿模型", str),
]
HOP = [
    ("hop_mode", "模式", ("sequence", "random")),
    ("hop_custom_table", "使用自定义频表", bool),
    ("hop_min_hz", "最低 RF (GHz)", 1e9),
    ("hop_max_hz", "最高 RF (GHz)", 1e9),
    ("hop_point_count", "频点数", 1),
    ("seed", "随机种子", 1),
    ("codes", "码流索引（从 1 开始）", list),
    ("hop_custom_hz", "自定义 RF (GHz)", list),
]
SCOPE = [
    ("scope_signal_channel", "信号通道", 1),
    ("scope_monitor_channel", "监视通道", 1),
    ("scope_capture_ch2", "同时保存监视通道", bool),
    ("scope_reference_plane", "测量位置", ("direct_dac", "chassis_rf")),
    ("scope_trigger_source", "触发源", ("CHANNEL", "AUX")),
    ("scope_trigger_channel", "触发通道", 1),
    ("scope_trigger_slope", "触发沿", ("POSitive", "NEGative", "EITHer")),
    ("scope_level_v", "触发电平 (V)", 1),
    ("scope_scale_v", "信号 (V/div)", 1),
    ("scope_range_s", "时间跨度 (µs)", 1e-6),
    ("scope_position_s", "水平位置 (µs)", 1e-6),
    ("scope_sample_rate_hz", "采样率 (GSa/s)", 1e9),
    ("scope_auto_points", "自动记录长度", bool),
    ("scope_points", "记录点数", 1),
    ("scope_timeout_s", "采集超时 (s)", 1),
    ("scope_offset_v", "垂直偏移 (V)", 1),
]
INTEGER = {
    "scope_port",
    "fpga_port",
    "hop_point_count",
    "seed",
    "scope_signal_channel",
    "scope_monitor_channel",
    "scope_trigger_channel",
    "scope_points",
}


def brief(value):
    from numpy import ndarray, generic

    if isinstance(value, dict):
        return {
            k: brief(v)
            for k, v in value.items()
            if k not in {"packet", "neutral_packet"}
        }
    if isinstance(value, ndarray):
        if value.size > 20:
            return f"array {value.shape}"
        return value.tolist()
    if isinstance(value, generic):
        return value.item()
    if isinstance(value, (bytes, bytearray)):
        return f"{len(value)} bytes"
    if isinstance(value, (list, tuple)):
        return [brief(v) for v in value] if len(value) <= 20 else f"{len(value)} 条"
    return value


class LabWindow:
    def __init__(self, window, session):
        self.window = window
        self.session = session
        self.vars = {}
        self.converters = {}
        self.pending = set()
        self.messages = Queue()
        self.buttons = {}
        self.alive = True
        self.next_poll = time.monotonic() + 5
        self.record = session.settings.default_record
        self.saved_state = self.record.get("ui_state", {})
        self.status = tk.StringVar(window)
        self.view = tk.StringVar(
            window, value=self.saved_state.get("preview_view", "频率轨迹")
        )
        self.name = tk.StringVar(window, value=self.saved_state.get("capture_name", ""))
        self.origin = tk.StringVar(window)
        self.scope_choice = tk.StringVar(
            window, value=session.settings.instruments["active"]["scope"]
        )
        self.form_document = None
        self.drafts = deepcopy(self.saved_state.get("drafts", {}))
        self.page_key = None
        self.mode_widget = None
        window.title("DDS 波形实验室")
        width = min(1440, max(320, window.winfo_screenwidth() - 32))
        height = min(760, max(240, window.winfo_screenheight() - 100))
        window.geometry(f"{width}x{height}")
        window.resizable(False, False)
        outer = tk.Canvas(window, highlightthickness=0)
        outer.grid(row=0, column=0, sticky="nsew")
        window.rowconfigure(0, weight=1)
        window.columnconfigure(0, weight=1)
        if width < 1440:
            h = ttk.Scrollbar(window, orient="horizontal", command=outer.xview)
            h.grid(row=1, column=0, sticky="ew")
            outer.configure(xscrollcommand=h.set)
        if height < 760:
            v = ttk.Scrollbar(window, command=outer.yview)
            v.grid(row=0, column=1, sticky="ns")
            outer.configure(yscrollcommand=v.set)
        page = ttk.Frame(outer, padding=10)
        outer.create_window(0, 0, anchor="nw", window=page, width=1440, height=760)
        outer.configure(scrollregion=(0, 0, 1440, 760))
        ttk.Label(page, textvariable=self.status, font=("Segoe UI", 12, "bold")).pack(
            anchor="w", pady=(0, 8)
        )
        body = ttk.Frame(page)
        body.pack(fill="both", expand=True)
        left = ttk.Frame(body, width=650)
        left.pack(side="left", fill="both", padx=(0, 8))
        left.pack_propagate(False)
        right = self.right_tabs = ttk.Notebook(body)
        right.pack(side="right", expand=True, fill="both")
        self.params = ttk.Notebook(left)
        self.params.pack(fill="x")
        for title, specs in (
            ("基本波形", BASIC),
            ("LFM 拼接与补偿", COMP),
            ("捷变频", HOP),
        ):
            tab = ttk.Frame(self.params, padding=8)
            self.params.add(tab, text=title)
            self.form(tab, specs)
            row = ttk.Frame(tab)
            row.grid(row=6, column=0, columnspan=4, sticky="w", pady=6)
            if specs is BASIC:
                self.button(row, "swap", "交换扫频起止", self.swap)
            elif specs is COMP:
                self.button(row, "model", "选择 MAT", self.pick_model)
                self.button(row, "map", "按目标 RF 分配", self.map_channels)
                self.button(row, "rows", "编辑双通道参数", self.channel_editor)
                self.button(row, "model_info", "模型详情", self.model_info)
            else:
                self.button(row, "regen", "生成预期序列", self.regenerate)
                self.button(row, "table", "查看频点 / 码流", self.show_table)
        bar = ttk.Frame(left)
        bar.pack(fill="x", pady=5)
        for k, label, fn in (
            ("preview", "生成预览", self.preview),
            ("load", "预加载", lambda: self.hardware("preload")),
            ("start", "启动输出", lambda: self.hardware("start")),
            ("stop", "停止输出", self.emergency),
            ("defaults", "恢复默认", self.reset_config),
        ):
            self.button(bar, k, label, fn)
        plotbar = ttk.Frame(left)
        plotbar.pack(fill="x")
        ttk.Label(plotbar, text="离线预览").pack(side="left")
        selector = ttk.Combobox(
            plotbar,
            textvariable=self.view,
            state="readonly",
            values=("频率轨迹", "时域", "频谱", "H 模型详情", "256 条目"),
            width=12,
        )
        selector.pack(side="left", padx=8)
        selector.bind("<<ComboboxSelected>>", lambda _: self.guard(self.plot_preview))
        self.figure = Figure(figsize=(6, 2.6), dpi=90, layout="constrained")
        plot_host = ttk.Frame(left)
        plot_host.pack(fill="both", expand=True)
        self.chart = FigureCanvasTkAgg(self.figure, plot_host)
        self.chart.get_tk_widget().pack(fill="both", expand=True)
        self.detail_box = tk.Text(plot_host, wrap="none", width=64, height=10)
        bar = ttk.Frame(left)
        bar.pack(fill="x", pady=3)
        for k, label, fn in (
            ("saveconfig", "导出配置", self.export_config),
            ("loadconfig", "载入预设", self.import_config),
            ("save_default", "设为下次默认", self.save_default),
            ("json", "完整参数 JSON", self.experiment_editor),
        ):
            self.button(bar, k, label, fn)
        device = self.tab(right, "设备与自检")
        ttk.Label(device, text="示波器预设").grid(row=0, column=0, sticky="w")
        cb = ttk.Combobox(
            device,
            textvariable=self.scope_choice,
            state="readonly",
            width=18,
            values=self.scope_ids(session.settings.instruments),
        )
        self.scope_menu = cb
        cb.grid(row=0, column=1, sticky="w")
        cb.bind("<<ComboboxSelected>>", lambda _: self.guard(self.select_scope))
        self.form(
            device,
            [
                ("fpga_host", "FPGA IP", str),
                ("fpga_port", "端口", 1),
                ("scope_host", "示波器 IP", str),
                ("scope_port", "端口", 1),
                ("scope_serial", "预期序列号", str),
            ],
            1,
        )
        row = ttk.Frame(device)
        row.grid(row=5, columnspan=4, sticky="w", pady=8)
        for k, label, fn in (
            ("fpga", "连接 FPGA", lambda: self.hardware("connect_fpga")),
            ("scope", "连接示波器", lambda: self.hardware("connect_scope")),
            ("connect_all", "连接全部", lambda: self.hardware("connect_all")),
            ("status", "查询 FPGA", lambda: self.hardware("status")),
        ):
            self.button(row, k, label, fn)
        row = ttk.Frame(device)
        row.grid(row=6, columnspan=4, sticky="w")
        for k, label, fn in (
            ("off_fpga", "断开 FPGA", lambda: self.hardware("disconnect", "fpga")),
            ("off_scope", "断开示波器", lambda: self.hardware("disconnect", "scope")),
            ("instruments", "仪器 JSON", self.instrument_editor),
            ("check", "离线自检", self.check),
        ):
            self.button(row, k, label, fn)
        cap = self.tab(right, "示波器采集")
        self.form(cap, SCOPE)
        row = ttk.Frame(cap)
        row.grid(row=9, columnspan=4, sticky="w", pady=8)
        ttk.Label(row, text="采集名称").pack(side="left")
        ttk.Entry(row, textvariable=self.name, width=28).pack(side="left")
        for k, label, fn in (
            ("read", "读取实际设置", lambda: self.hardware("scope_io")),
            ("apply", "应用并回读", lambda: self.hardware("scope_io", True)),
        ):
            self.button(row, k, label, fn)
        row = ttk.Frame(cap)
        row.grid(row=10, columnspan=4, sticky="w")
        for k, label, fn in (
            ("current", "读取已有记录", lambda: self.acquire(False)),
            ("fresh", "输出并采集", lambda: self.acquire(True)),
            ("save", "保存采集", self.save_capture),
            ("folder", "选择数据目录", self.pick_folder),
        ):
            self.button(row, k, label, fn)
        analysis = self.tab(right, "质量分析")
        row = ttk.Frame(analysis)
        row.pack(fill="x")
        ttk.Label(row, text="脉冲起点 (µs，可留空)").pack(side="left")
        ttk.Entry(row, textvariable=self.origin, width=10).pack(side="left")
        self.button(row, "analyze", "分析本次采集", self.analyze)
        self.button(row, "archive", "分析历史 MAT", self.open_capture)
        self.button(row, "analyze_save", "分析并保存", lambda: self.analyze(True))
        row = ttk.Frame(analysis)
        row.pack(fill="x", pady=6)
        for label, method in (
            ("时域", "plot_capture"),
            ("频率轨迹", "plot_result"),
            ("STFT", "plot_stft"),
        ):
            self.button(
                row, method, label, lambda method=method: self.draw_analysis(method)
            )
        self.button(row, "save_analysis", "保存分析结果", self.save_capture)
        self.analysis_figure = Figure(figsize=(7, 3.6), dpi=90, layout="constrained")
        self.analysis_chart = FigureCanvasTkAgg(self.analysis_figure, analysis)
        self.analysis_chart.get_tk_widget().pack(fill="both", expand=True)
        self.metrics = tk.Text(analysis, height=7, wrap="word")
        self.metrics.pack(fill="x")
        self.log = tk.Text(
            page, height=5, wrap="word", background="#f2f4f6", relief="flat"
        )
        self.log.pack(fill="x", pady=(6, 0))
        help_tab = self.tab(right, "使用说明")
        ttk.Label(
            help_tab,
            wraplength=640,
            justify="left",
            text=(
                "先选择固件与仪器预设，再编译预览。确认 FPGA 停止后可预加载和启动。\n\n"
                "读取已有记录只下载当前示波器记录。输出并采集会武装示波器，启动 FPGA，触发完成后停止输出并下载。\n\n"
                "AUX 只用于触发；信号通道和辅助通道按实际接线设置。示波器 IP 与型号在设备页修改。\n\n"
                "采集目录由 paths.json 指定。保存包含原始波形、测量配置、事务记录和分析图。"
            ),
        ).pack(anchor="nw")
        saved_tab = self.saved_state.get("right_tab")
        for tab in right.tabs():
            if right.tab(tab, "text") == saved_tab:
                right.select(tab)
        self.initial_right_tab = self.right_title()
        self.show(self.session.config)
        self.initial_config = deepcopy(self.session.config)
        self.initial_view = self.view.get()
        self.route_page()
        self.params.bind(
            "<<NotebookTabChanged>>", lambda _: self.guard(self.select_page)
        )
        self.mode_widget.bind(
            "<<ComboboxSelected>>", lambda _: self.guard(self.select_mode)
        )
        self.message("离线就绪。预览可在未连接设备时运行。")
        for error in (
            session.settings.default_error,
            session.settings.instrument_error,
        ):
            if error:
                self.message(error)
        self.after_id = window.after(50, self.drain)
        window.protocol("WM_DELETE_WINDOW", lambda: self.guard(self.close))

    def tab(self, book, title):
        frame = ttk.Frame(book, padding=10)
        book.add(frame, text=title)
        return frame

    def form(self, parent, specs, offset=0):
        for i, (key, label, unit) in enumerate(specs):
            row, col = offset + i // 2, 2 * (i % 2)
            var = (
                tk.BooleanVar(self.window)
                if unit is bool
                else tk.StringVar(self.window)
            )
            self.vars[key] = var
            self.converters[key] = unit
            ttk.Label(parent, text=label).grid(
                row=row, column=col, sticky="w", padx=(3, 6), pady=4
            )
            if isinstance(unit, tuple):
                field = ttk.Combobox(
                    parent, textvariable=var, values=unit, state="readonly", width=17
                )
            elif unit is bool:
                field = ttk.Checkbutton(parent, variable=var)
            else:
                field = ttk.Entry(parent, textvariable=var, width=20)
            if key == "mode":
                self.mode_widget = field
            field.grid(row=row, column=col + 1, sticky="ew", padx=(0, 12))
            parent.columnconfigure(col + 1, weight=1)

    def button(self, parent, key, text, fn):
        b = ttk.Button(parent, text=text, command=lambda: self.guard(fn))
        b.pack(side="left", padx=2)
        self.buttons[key] = b

    def guard(self, fn):
        try:
            fn()
        except Exception as e:
            self.message(str(e))
            messagebox.showerror("操作未完成", str(e), parent=self.window)

    def message(self, txt):
        self.session.note(txt)
        self.log.insert("end", self.session.history[-1] + "\n")
        self.log.see("end")
        self.refresh()

    def refresh(self):
        s = self.session
        self.status.set(
            f"DDS 波形实验室     |    PS {s.settings.selection[1]}    |    FPGA {s.output}    |    示波器 {s.config['scope_model']} {'已连接' if s.scope else '未连接'}    |    波形 {'已预加载' if s.loaded else ('已编译' if s.bundle else '待编译')}"
        )
        editable = s.output == "STOPPED" or not s.contacted and s.output == "UNKNOWN"
        ready = s.fpga is not None and s.output == "STOPPED"
        measured = s.capture is not None
        valid = measured and s.capture.get("integrity", {}).get("valid", False)
        gates = dict(
            load=ready and s.bundle is not None,
            start=ready and s.loaded,
            fresh=ready and s.loaded and s.scope is not None,
            current=s.scope is not None,
            read=s.scope is not None,
            apply=s.scope is not None,
            off_scope=s.scope is not None,
            off_fpga=s.fpga is not None,
            status=s.fpga is not None,
            save=measured,
            analyze=valid,
            analyze_save=valid,
            save_analysis=s.analysis is not None,
            plot_capture=measured,
            plot_result=s.analysis is not None,
            plot_stft=s.analysis is not None and "stft_db" in s.analysis,
        )
        for k in (
            "preview",
            "swap",
            "map",
            "regen",
            "defaults",
            "loadconfig",
            "json",
            "model",
            "instruments",
            "rows",
        ):
            gates[k] = editable
        for k, b in self.buttons.items():
            if k == "stop":
                enable = "stop" not in self.pending and (
                    s.output != "STOPPED" or s.fpga is not None
                )
            else:
                enable = not self.pending and gates.get(k, True)
            b.state(["!disabled"] if enable else ["disabled"])

    def show(self, cfg):
        for key, var in self.vars.items():
            unit = self.converters[key]
            value = cfg.get(key, "")
            if unit is list:
                scale = 1e9 if key == "hop_custom_hz" else 1
                var.set(",".join(format(float(x) / scale, ".12g") for x in value))
            elif isinstance(unit, (int, float)):
                var.set(format(float(value) / unit, ".14g"))
            else:
                var.set(value)
        self.form_document = deepcopy(cfg)
        self.refresh()

    def read(self):
        cfg = deepcopy(self.form_document)
        for key, var in self.vars.items():
            unit = self.converters[key]
            value = var.get()
            if unit is list:
                values = [
                    float(x.strip())
                    for x in value.replace("，", ",").split(",")
                    if x.strip()
                ]
                if key == "codes" and any(x != int(x) for x in values):
                    raise ValueError("码流须为整数")
                value = (
                    [int(x) for x in values]
                    if key == "codes"
                    else [x * 1e9 for x in values]
                )
            elif isinstance(unit, (int, float)):
                value = float(value) * unit
                if key in INTEGER:
                    if not value.is_integer():
                        raise ValueError(f"{key} 须为整数")
                    value = int(value)
                old = cfg.get(key)
                if isinstance(old, (int, float)) and np.isclose(
                    old, value, rtol=1e-14, atol=0
                ):
                    value = old
            cfg[key] = value
        if cfg["mode"] != "LFM":
            cfg.update(
                compensation_enabled=False,
                lfm_custom_channels=False,
                stitch_enabled=False,
            )
        elif cfg["compensation_enabled"]:
            cfg["lfm_custom_channels"] = True
        elif self.form_document.get("compensation_enabled"):
            cfg["lfm_custom_channels"] = False
        return cfg

    def launch(self, label, work, callback=None):
        if self.pending and label != "stop":
            raise ValueError("请等待当前操作完成")
        self.pending.add(label)
        self.refresh()

        def run():
            try:
                result, error = work(), None
            except Exception as exc:
                result, error = None, exc
            self.messages.put((label, result, error, callback))

        Thread(target=run, daemon=True, name="dds-" + label).start()

    def drain(self):
        try:
            while True:
                label, result, error, callback = self.messages.get_nowait()
                self.pending.discard(label)
                if error:
                    self.message(f"{label} 失败 · {error}")
                else:
                    if label != "轮询":
                        self.message(f"{label} 完成")
                    if callback:
                        self.guard(lambda: callback(result))
                self.refresh()
        except Empty:
            pass
        if self.alive:
            now = time.monotonic()
            if now >= self.next_poll:
                self.next_poll = now + 5
                if (
                    not self.pending
                    and not self.session.mock
                    and getattr(self.session.fpga, "connected", False)
                ):
                    self.launch("轮询", self.session.status)
            self.after_id = self.window.after(50, self.drain)

    def commit_fields(self):
        cfg = self.read()
        if cfg != self.session.config:
            self.session.edit(cfg)
        self.show(self.session.config)

    def hardware(self, method, *args):
        if method not in ("status", "disconnect", "save"):
            self.commit_fields()
        self.launch(
            method, lambda: getattr(self.session, method)(*args), self.after_device
        )

    def after_device(self, r):
        self.show(self.session.config)
        if isinstance(r, dict):
            self.message(json.dumps(brief(r), ensure_ascii=False, default=str)[:1400])

    def preview(self):
        self.commit_fields()

        def show_compiled(bundle):
            self.show(self.session.config)
            if bundle.get("rf_target") or bundle["mode"] == "HOP":
                self.view.set("频率轨迹")
            self.plot_preview()

        self.launch("编译", self.session.preview, show_compiled)

    def emergency(self):
        self.launch("stop", self.session.stop, self.after_device)

    def right_title(self):
        return self.right_tabs.tab(self.right_tabs.select(), "text")

    def plot_preview(self):
        view = self.view.get()
        if view in ("H 模型详情", "256 条目"):
            self.chart.get_tk_widget().pack_forget()
            self.detail_box.pack(fill="both", expand=True)
            self.detail_box.delete("1.0", "end")
            if view == "H 模型详情":
                from .planning import model_details

                path = self.vars["quality_file"].get()
                if path:
                    detail = model_details(self.session.settings.root, path)
                    self.detail_box.insert(
                        "1.0",
                        json.dumps(
                            brief(detail), ensure_ascii=False, indent=2, default=str
                        ),
                    )
            else:
                rows = (self.session.bundle or {}).get("hop_table", [])
                self.detail_box.insert(
                    "end",
                    "序号     目标 RF (GHz)    量化 RF (GHz)    DAC     量化 DAC (GHz)\n",
                )
                for r in rows:
                    self.detail_box.insert(
                        "end",
                        f"{r['Index']:4}     {r['TargetRF_Hz'] / 1e9:12.8f}     {r['ActualRF_Hz'] / 1e9:12.8f}      {r['DAC_Channel']}     {r['ActualDAC_Hz'] / 1e9:12.8f}\n",
                    )
            return
        self.detail_box.pack_forget()
        self.chart.get_tk_widget().pack(fill="both", expand=True)
        self.figure.clear()
        b = self.session.bundle
        if b is not None:
            ax = self.figure.subplots()
            t = np.asarray(b["preview_time_s"])
            v = np.asarray(b["preview_voltage_v"])
            if self.view.get() == "时域":
                ax.plot(t * 1e6, v)
                ax.set(xlabel="Time (µs)", ylabel="Amplitude")
            elif self.view.get() == "频谱" and len(t) > 1:
                a = np.abs(np.fft.rfft(v))
                ax.plot(
                    np.fft.rfftfreq(len(v), np.median(np.diff(t))) / 1e9,
                    20 * np.log10(np.maximum(a, 1e-15) / max(a.max(), 1e-15)),
                )
                ax.set(xlabel="Frequency (GHz)", ylabel="dB")
            elif self.view.get() == "频率轨迹":
                x = np.asarray(b["reference_time_s"]) * 1e6
                if self.session.config["mode"] == "HOP":
                    x = np.arange(len(b["quantized_frequency_hz"])) + 1
                for k in ("reference_frequency_hz", "quantized_frequency_hz"):
                    y = np.asarray(b[k])
                    if len(x) == len(y):
                        ax.plot(x, y / 1e9, label=k.split("_")[0])
                ax.set(
                    xlabel="Trigger"
                    if self.session.config["mode"] == "HOP"
                    else "Time (µs)",
                    ylabel="GHz",
                )
                if ax.lines:
                    ax.legend()
            self.message(str(b.get("summary", "")))
        self.chart.draw_idle()

    def route_page(self):
        c = self.session.config
        idx = (
            2
            if c["mode"] == "HOP"
            else int(
                c["mode"] == "LFM"
                and (
                    c.get("compensation_enabled")
                    or c.get("lfm_custom_channels")
                    or c.get("stitch_enabled")
                )
            )
        )
        self.page_key = ("basic_" + c["mode"], "comp", "hop")[idx]
        self.params.select(idx)

    def select_mode(self):
        mode = self.vars["mode"].get()
        if mode == "HOP":
            self.params.select(2)
        else:
            self.switch_draft("basic_" + mode)

    def select_page(self):
        idx = self.params.index("current")
        if idx == 0:
            mode = self.vars["mode"].get()
            key = "basic_" + ("LFM" if mode == "HOP" else mode)
        else:
            key = ("comp", "hop")[idx - 1]
        if key != self.page_key:
            self.switch_draft(key)

    def switch_draft(self, key):
        if self.pending:
            self.route_page()
            return
        old = self.read()
        # The combobox may already display the new mode while fields still belong to the old one.
        if self.page_key.startswith("basic_"):
            old["mode"] = self.page_key[6:]
        self.drafts[self.page_key] = deepcopy(old)
        new = deepcopy(self.drafts.get(key, old))
        if key in ("comp", "basic_LFM") and old["mode"] == "LFM":
            old = sync_lfm(old, "comp" if self.page_key == "comp" else "basic")
            for name in (
                "f0_hz",
                "f1_hz",
                "frequency_input",
                "pulse_s",
                "pri_s",
                "comp_rf_duration_s",
                "comp_rf_auto",
                "stitch_start_mhz",
                "stitch_stop_mhz",
                "amplitude",
                "phase_deg",
                "compensation_channels",
            ):
                new[name] = old[name]
        new.update(
            {
                k: v
                for k, v in old.items()
                if k.startswith(("scope_", "fpga_")) or k == "expected_build_id"
            }
        )
        new.update(
            mode="HOP" if key == "hop" else ("LFM" if key == "comp" else key[6:]),
            lfm_custom_channels=key == "comp",
            compensation_enabled=key == "comp",
            stitch_enabled=False,
        )
        if key == "comp":
            new["h_boundary_policy"] = "hold"
        try:
            self.apply_form(new)
        except Exception:
            self.route_page()
            self.show(self.session.config)
            raise

    def apply_form(self, cfg):
        self.session.edit(cfg)
        self.show(self.session.config)
        self.route_page()
        self.plot_preview()

    def swap(self):
        cfg = self.read()
        cfg["f0_hz"], cfg["f1_hz"] = cfg["f1_hz"], cfg["f0_hz"]
        self.apply_form(cfg)

    def reset_config(self):
        cfg = defaults(self.session.settings.root)
        cap = self.session.settings.firmware
        cfg.update(
            frequency_input="RF", f0_hz=cap["rf_band_hz"][0], f1_hz=cap["rf_band_hz"][1]
        )
        self.apply_form(self.session.settings.with_instruments(cfg))

    def regenerate(self):
        cfg = self.read()
        cfg["mode"] = "HOP"
        self.apply_form(regenerate_hop(cfg))

    def map_channels(self):
        cfg = self.read()
        cfg.update(
            mode="LFM",
            compensation_enabled=True,
            lfm_custom_channels=True,
            comp_rf_auto=True,
        )
        self.apply_form(map_comp_rf(cfg))

    def pick_model(self):
        path = filedialog.askopenfilename(
            initialdir=self.session.settings.paths["models_dir"],
            filetypes=[("补偿模型", "*.mat")],
        )
        if path:
            self.vars["quality_file"].set(path)
            self.vars["mode"].set("LFM")
            self.vars["compensation_enabled"].set(True)

    def model_info(self):
        from .planning import model_details

        self.editor(
            "补偿模型",
            brief(
                model_details(
                    self.session.settings.root, self.vars["quality_file"].get()
                )
            ),
        )

    def channel_editor(self):
        cfg = self.read()
        rows = cfg["compensation_channels"]
        if len(rows) == 22:
            rows = [rows[::2], rows[1::2]]

        def apply(value):
            if len(value) != 2 or any(len(row) != 11 for row in value):
                raise ValueError("需要两行，每行 11 项")
            cfg.update(
                mode="LFM",
                lfm_custom_channels=True,
                comp_rf_auto=False,
                compensation_channels=value,
            )
            self.apply_form(cfg)

        self.editor(
            "两路参数 · 类型, 起/止 MHz, 脉宽/延迟 µs, 幅度, 相位°, 前移 ps, 修正°, Nyquist, 使能",
            rows,
            apply,
        )

    def show_table(self):
        cfg = regenerate_hop(self.read())
        self.editor(
            "捷变频点与触发索引",
            {k: cfg.get(k) for k in ("hop_table_hz", "hop_preview_codes", "codes")},
        )

    def save_default(self):
        self.commit_fields()
        path = self.session.settings.paths["user_config_file"]
        if not self.session.settings.default_file_matches(self.record):
            raise ValueError("默认配置已在外部更新，请另存或重新载入")
        self.drafts[self.page_key] = deepcopy(self.session.config)
        ui = {
            **self.saved_state,
            "capture_name": self.name.get(),
            "drafts": self.drafts,
            "preview_view": self.view.get(),
            "right_tab": self.right_title(),
        }
        self.session.settings.save_experiment(path, self.session.config, ui)
        self.session.settings.persist_active_settings(self.session.config)
        self.record = self.session.settings.default_record = read_json(path)
        self.initial_view = self.view.get()
        self.initial_config = deepcopy(self.session.config)

    def export_config(self):
        path = filedialog.asksaveasfilename(defaultextension=".json")
        if path:
            self.session.settings.save_experiment(path, self.read())

    def import_config(self):
        path = filedialog.askopenfilename(
            initialdir=self.session.settings.paths["presets_dir"],
            filetypes=[("实验预设", "*.json")],
        )
        if path:
            self.apply_form(self.session.settings.experiment(path))

    def editor(self, title, value, apply=None):
        child = tk.Toplevel(self.window)
        child.title(title)
        child.transient(self.window)
        width = min(1040, max(320, child.winfo_screenwidth() - 32))
        height = min(700, max(240, child.winfo_screenheight() - 100))
        child.geometry(f"{width}x{height}")
        child.resizable(False, False)
        host = ttk.Frame(child)
        host.pack(fill="both", expand=True)
        box = tk.Text(host, width=80, height=20, wrap="none")
        scroll_y = ttk.Scrollbar(host, command=box.yview)
        scroll_x = ttk.Scrollbar(host, orient="horizontal", command=box.xview)
        box.configure(yscrollcommand=scroll_y.set, xscrollcommand=scroll_x.set)
        box.grid(row=0, column=0, sticky="nsew")
        scroll_y.grid(row=0, column=1, sticky="ns")
        scroll_x.grid(row=1, column=0, sticky="ew")
        host.rowconfigure(0, weight=1)
        host.columnconfigure(0, weight=1)
        child.grab_set()
        box.insert("1.0", json.dumps(value, ensure_ascii=False, indent=2, default=str))
        if apply:

            def accept():
                apply(json.loads(box.get("1.0", "end")))
                child.destroy()

            ttk.Button(child, text="应用", command=lambda: self.guard(accept)).pack()
        else:
            box.configure(state="disabled")

    def experiment_editor(self):
        self.editor("完整实验参数（SI 单位）", self.read(), self.apply_form)

    def apply_instruments(self, doc):
        conf = self.session.settings
        if not conf.instrument_file_is_current():
            raise ValueError("仪器 JSON 已被外部修改，请重开界面后编辑")
        candidate = conf.with_instruments(self.read(), doc)
        self.apply_form(candidate)
        conf.save_instruments(doc)
        self.scope_menu.configure(values=self.scope_ids(doc))
        self.scope_choice.set(doc["active"]["scope"])

    @staticmethod
    def scope_ids(doc):
        profiles = doc["profiles"]["scope"]
        return [
            p["id"] for p in ([profiles] if isinstance(profiles, dict) else profiles)
        ]

    def instrument_editor(self):
        self.editor(
            "仪器预设 · active 选择型号",
            self.session.settings.instruments,
            self.apply_instruments,
        )

    def select_scope(self):
        doc = deepcopy(self.session.settings.instruments)
        doc["active"]["scope"] = self.scope_choice.get()
        self.apply_instruments(doc)

    def acquire(self, fresh):
        self.commit_fields()
        name = self.name.get()
        self.launch(
            "新触发采集" if fresh else "读取已有记录",
            lambda: self.session.acquire(name, fresh),
            lambda _: self.draw_analysis("plot_capture"),
        )

    def analyze(self, save=False):
        origin = self.origin.get().strip()
        origin = float(origin) * 1e-6 if origin else None

        def done(result):
            self.show_analysis(result)
            if save:
                self.save_capture()

        self.launch("分析", lambda: self.session.analyze(origin), done)

    def show_analysis(self, r):
        self.metrics.delete("1.0", "end")
        from .analysis import quality_rows

        rows = quality_rows(r)
        text = "\n".join(f"{name}   {value}" for name, value in rows)
        warnings = "\n".join(r.get("warnings", []))
        self.metrics.insert("1.0", f"{r.get('status', '')}\n{text}\n{warnings}")
        self.draw_analysis("plot_result")

    def draw_analysis(self, method):
        from . import analysis

        c = self.session.capture
        if c is None:
            raise ValueError("请先读取采集数据")
        self.analysis_figure.clear()
        if method == "plot_capture":
            analysis.plot_capture(c, figure=self.analysis_figure)
        elif self.session.analysis is None:
            raise ValueError("请先分析当前采集")
        elif method == "plot_stft":
            analysis.plot_stft(self.session.analysis, figure=self.analysis_figure)
        else:
            analysis.plot_result(self.session.analysis, figure=self.analysis_figure)
        self.analysis_chart.draw_idle()

    def open_capture(self):
        from .analysis import load_capture, analyze

        path = filedialog.askopenfilename(filetypes=[("采集记录", "*.mat")])
        if not path:
            return

        def offline():
            cap = load_capture(path)
            cfg = cap.get("measurement_config", cap.get("config"))
            if not cfg:
                raise ValueError("历史文件缺少测量参考，请通过独立分析入口指定实验参数")
            return analyze(cap, cfg)

        self.launch(
            "分析历史记录", offline, lambda r: self.editor("历史记录分析结果", brief(r))
        )

    def save_capture(self):
        from .analysis import plot_capture, plot_result, plot_stft
        from .analysis.storage import staged

        def save():
            s = self.session
            folder = s.save()
            plots = [("capture", plot_capture, s.capture)]
            if s.analysis:
                plots.append(("analysis", plot_result, s.analysis))
                if "stft_db" in s.analysis:
                    plots.append(("stft", plot_stft, s.analysis))
            for name, draw, data in plots:
                if data is None:
                    continue
                with staged(folder / (name + ".png")) as tmp:
                    draw(data).savefig(tmp, format="png")
            return folder

        self.launch("保存采集与图像", save, lambda folder: self.message(str(folder)))

    def pick_folder(self):
        path = filedialog.askdirectory(
            initialdir=self.session.settings.paths["data_dir"]
        )
        if path:
            self.session.settings.set_data_root(path)

    def check(self):
        from .selfcheck import selfcheck

        self.launch(
            "离线自检",
            lambda: selfcheck(self.session.settings),
            lambda r: self.editor("离线自检", r),
        )

    def close(self):
        if self.pending:
            self.message("请等待当前操作结束；输出可随时停止。")
            return
        if self.session.contacted and self.session.output != "STOPPED":
            if not messagebox.askyesno(
                "FPGA 输出未确认停止",
                "关闭前发送停止命令并读取状态？",
                parent=self.window,
            ):
                return
            self.launch("stop", self.session.stop, lambda _: self.close())
            return
        try:
            changed = (
                self.read() != self.initial_config
                or self.name.get() != self.saved_state.get("capture_name", "")
                or self.right_title() != self.initial_right_tab
                or self.view.get() != self.initial_view
            )
            if changed and self.session.settings.default_file_matches(self.record):
                self.save_default()
        except (ValueError, OSError) as exc:
            if not messagebox.askyesno(
                "关闭窗口",
                f"设置未保存。{exc}\n放弃此次界面编辑并关闭？",
                parent=self.window,
            ):
                return
        for device in ("scope", "fpga"):
            self.session.disconnect(device)
        self.alive = False
        self.window.after_cancel(self.after_id)
        self.window.destroy()
