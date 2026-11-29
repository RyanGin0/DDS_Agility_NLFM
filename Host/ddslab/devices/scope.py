"""Keysight Infiniium connection, frozen-record download and fresh acquisitions."""

import contextlib
import datetime as dt
import os
from pathlib import Path
import re
import tempfile
import threading
import time
import uuid

from . import scpi
from .wire import endpoint


def _record_id(value):
    if (
        not isinstance(value, str)
        or not value
        or value in {".", ".."}
        or re.search(r'[\x00-\x1f/\\:*?"<>|]', value)
    ):
        raise ValueError("invalid capture ID")
    return value


def _publish(path, writer):
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists():
        raise FileExistsError(path)
    with tempfile.NamedTemporaryFile(
        dir=path.parent, suffix=path.suffix, delete=False
    ) as out:
        tmp = Path(out.name)
    try:
        writer(tmp)
        # Windows rename and POSIX link both refuse an existing destination.
        if os.name == "nt":
            os.rename(tmp, path)
        else:
            os.link(tmp, path)
    finally:
        tmp.unlink(missing_ok=True)


def decode_channel(channel, preamble, order, block, payload):
    import numpy as np

    fields = preamble.strip().split(",")
    if len(fields) < 24:
        raise ValueError("incomplete Infiniium RAW preamble")
    width, kind, points, _, dx, x0, xref, dy, y0, yref = map(scpi.finite, fields[:10])
    if (
        width not in (1, 2)
        or kind != 1
        or not points.is_integer()
        or points <= 0
        or dx <= 0
        or dy <= 0
        or len(payload) != points * width
    ):
        raise ValueError("inconsistent Infiniium RAW preamble or payload length")
    if order not in ("LSBF", "LSBFIRST", "MSBF", "MSBFIRST"):
        raise ValueError("unrecognized byte order")
    dtype = "i1" if width == 1 else ("<i2" if order.startswith("L") else ">i2")
    raw = np.frombuffer(payload, dtype=dtype)
    return dict(
        channel=channel,
        preamble=preamble,
        byte_order=order,
        raw_codes=raw,
        raw_bytes=np.frombuffer(payload, dtype="u1"),
        ieee_block=np.frombuffer(block, dtype="u1"),
        points=int(points),
        axis_interval_s=dx,
        sample_valid=np.ones(raw.size, dtype=bool),
        time_s=(np.arange(raw.size, dtype=float) - xref) * dx + x0,
        voltage_v=(raw.astype(float) - yref) * dy + y0,
    )


def record_evidence(channel):
    import numpy as np

    fields = channel["preamble"].split(",")
    evidence = dict(bandwidth_verified=False, clipping_known=False)
    if len(fields) < 24:
        return evidence
    try:
        lo, hi = float(fields[23]), float(fields[22])
        if np.isfinite([lo, hi]).all() and 0 <= lo < hi:
            evidence.update(bandwidth_verified=True, passband_hz=[lo, hi])
    except ValueError:
        pass
    raw = channel["raw_codes"]
    if (
        fields[:2] == ["2", "1"]
        and raw.dtype.kind == "i"
        and raw.dtype.itemsize == 2
        and raw.size
    ):
        flags = 0
        for offset in range(0, raw.size, 1 << 20):
            part = raw[offset : offset + (1 << 20)]
            flags |= int(np.any(part == -32736)) | (2 * int(np.any(part == 30720)))
            if flags == 3:
                break
        evidence.update(clipping_known=True, clipped_status=flags)
    return evidence


class ScopeAdapter:
    def __init__(
        self,
        host,
        port,
        model,
        serial="",
        timeout=10,
        signal_channel=1,
        *,
        max_block_bytes=256 << 20,
        transport_factory=None,
        profile=None,
    ):
        self.address = endpoint(host, port, timeout)
        self.model = model.strip().upper()
        (
            self.count,
            self.nominal,
            self.input_modes,
            self.clip_query,
            self.bandwidth_query,
        ) = scpi.descriptor(self.model, profile or {})
        if type(signal_channel) is not int or not 1 <= signal_channel <= self.count:
            raise ValueError("invalid signal channel")
        if type(max_block_bytes) is not int or not 0 < max_block_bytes < 2**31:
            raise ValueError("invalid maximum block size")
        self.signal_channel, self.timeout, self.serial = signal_channel, timeout, serial
        self.maximum = max_block_bytes
        self._factory = transport_factory or scpi.Scpi
        self._mock = transport_factory is not None
        self._io = None
        self._state = threading.RLock()
        self._busy = threading.Lock()
        self._local = threading.local()
        self._generation = 0
        self._inflight = self.armed = self.complete = self.connected = False
        self.identity = self.capture_id = ""
        self.last_settings = {}

    def _retire(self):
        self._generation += 1
        io, self._io = self._io, None
        self._inflight = self.armed = self.complete = self.connected = False
        self.identity = self.capture_id = ""
        self.last_settings = {}
        if io:
            io.close()

    def disconnect(self):
        with self._state:
            self._retire()

    def _check(self):
        if self._generation != self._local.generation or self._io is None:
            raise RuntimeError("scope disconnected or operation cancelled")

    @contextlib.contextmanager
    def _operation(self, connecting=False):
        if not self._busy.acquire(False):
            raise RuntimeError("scope operation in progress")
        try:
            with self._state:
                if connecting:
                    self._retire()
                elif not self.connected:
                    raise RuntimeError("scope disconnected")
                self._local.generation = self._generation
            yield
            self._check()
        finally:
            self._busy.release()

    def _call(self, method, *args):
        with self._state:
            self._check()
            io = self._io
            self._inflight = True
        try:
            value = getattr(io, method)(*args)
            self._check()
            return value
        except BaseException:
            with self._state:
                if io is self._io:
                    self._retire()
            raise
        finally:
            with self._state:
                if io is self._io:
                    self._inflight = False

    def _query(self, command):
        return self._call("query", command)

    def _write(self, command):
        self._call("write", command)

    def _bit(self, command):
        return scpi.bit(self._query(command))

    def _errors(self, allowed=(0,)):
        reply = self._query(":SYSTem:ERRor?")
        if int(reply.split(",", 1)[0].strip()) not in allowed:
            raise ValueError(f"SCPI: {reply}")
        return reply

    def _identity(self):
        identity = self._query("*IDN?")
        parts = [s.strip() for s in identity.split(",")]
        if (
            len(parts) < 2
            or parts[1].upper() != self.model
            or (self.serial and parts[2:3] != [self.serial])
        ):
            raise ValueError(f"unexpected scope identity: {identity}")
        self._errors()
        return identity

    def connect(self):
        with self._operation(connecting=True):
            try:
                io = self._factory(self.address, self.timeout)
                with self._state:
                    if self._generation != self._local.generation:
                        io.close()
                        raise RuntimeError("scope connection cancelled")
                    self._io = io
                self.identity = self._identity()
                bandwidth = self._bandwidth()
                self._check()
                self.connected = True
                return dict(
                    identity=self.identity,
                    profile=self.model,
                    bandwidth=bandwidth,
                    evidence_kind="mock" if self._mock else "measured",
                )
            except Exception:
                self.disconnect()
                raise

    def _bandwidth(self, record=None):
        if self.model == "DSOZ592A":
            if record:
                ev = record_evidence(record)
                if ev["bandwidth_verified"]:
                    return dict(
                        effective_hz=ev["passband_hz"][1],
                        passband_hz=ev["passband_hz"],
                        verified=True,
                        source="signal-channel frozen preamble",
                    )
            both = self._bit(":CHANnel2:DISPlay?")
            self._errors()
            return dict(
                effective_hz=min(self.nominal, 33e9) if both else self.nominal,
                verified=False,
                channel2_display=both,
                source="model ceiling",
            )
        if not self.bandwidth_query:
            return dict(
                effective_hz=self.nominal, verified=False, source="model ceiling"
            )
        base = f":CHANnel{self.signal_channel}:ISIM:"
        options = self._query("*OPT?")
        aq = scpi.positive(self._query(":ACQuire:BANDwidth?"))
        frame = scpi.positive(self._query(":ACQuire:BANDwidth:FRAMe?"))
        limit = self._bit(base + "BWLimit?")
        bandwidth = self._query(base + "BANDwidth?")
        kind = self._query(base + "BWLimit:TYPE?")
        verified = not limit or scpi.token(kind) in {
            "WALL",
            "GAUSSIAN",
            "GAUS",
            "BUTTERWORTH",
            "BUTT",
        }
        low = min(aq, frame)
        if limit:
            value = scpi.positive(bandwidth)
            if verified:
                low = min(low, value)
        self._errors()
        return dict(
            effective_hz=low,
            verified=verified,
            acquisition_hz=aq,
            frame_hz=frame,
            options=options,
            signal_limit_enabled=limit,
            filter_type=kind,
            signal_filter_hz=bandwidth,
            signal_channel=self.signal_channel,
            source="acquisition, frame and signal filter readback",
        )

    def _settings(self, hysteresis=False):
        q = self._query
        source = scpi.token(q(":TRIGger:EDGE:SOURce?"))
        trigger = dict(
            mode=scpi.token(q(":TRIGger:MODE?")),
            source=source,
            slope=scpi.token(q(":TRIGger:EDGE:SLOPe?")),
            sweep=scpi.token(q(":TRIGger:SWEep?")),
        )
        trigger["level_v"] = (
            scpi.finite(q(":TRIGger:LEVel? " + source))
            if re.fullmatch(r"CHAN(?:NEL)?[1-8]|AUX", source)
            else float("nan")
        )
        if hysteresis:
            trigger["hysteresis"] = scpi.token(q(":TRIGger:HYSTeresis?"))
        points = scpi.positive(q(":ACQuire:POINts?"))
        if not points.is_integer():
            raise ValueError("invalid scope record depth")
        out = dict(
            trigger=trigger,
            channels=[],
            timebase_scale_s=scpi.positive(q(":TIMebase:SCALe?")),
            timebase_position_s=scpi.finite(q(":TIMebase:POSition?")),
            acquisition_mode_reply=q(":ACQuire:MODE?"),
            acquire_points=int(points),
            sample_rate_hz=scpi.positive(q(":ACQuire:SRATe?")),
            acquire_points_auto=self._bit(":ACQuire:POINts:AUTO?"),
        )
        for ch in range(1, self.count + 1):
            base = f":CHANnel{ch}:"
            out["channels"].append(
                dict(
                    channel=ch,
                    display=self._bit(base + "DISPlay?"),
                    scale_v=scpi.positive(q(base + "SCALe?")),
                    offset_v=scpi.finite(q(base + "OFFSet?")),
                    coupling=scpi.canonical(q(base + "INPut?")),
                )
            )
        self._errors()
        self.last_settings = out
        return out

    def read_settings(self):
        with self._operation():
            try:
                return self._settings(
                    "hysteresis" in self.last_settings.get("trigger", {})
                )
            except Exception:
                self.disconnect()
                raise

    def validate_settings(self, settings):
        return scpi.setting_commands(settings, self.model, self.count, self.input_modes)

    def apply(self, settings):
        commands = self.validate_settings(settings)
        with self._operation():
            self._identity()
            self.complete = self.armed = False
            self.last_settings = {}
            try:
                if not self._bit(":STOP;*OPC?"):
                    raise ValueError("scope STOP unconfirmed")
                for cmd, query, expected in commands:
                    self._write(cmd)
                    self._errors()
                    scpi.verify(self._query(query), expected, query)
                out = self._settings("hysteresis" in settings.get("trigger", {}))
                out["bandwidth"] = self._bandwidth()
                return out
            except Exception:
                self.disconnect()
                raise

    def arm(self, capture_id=None):
        capture_id = _record_id(
            capture_id if capture_id is not None else str(uuid.uuid4())
        )
        with self._operation():
            self.complete = self.armed = False
            self.capture_id = capture_id
            if not self._bit(":STOP;*OPC?"):
                raise ValueError("scope STOP unconfirmed")
            self._bit(":ADER?")
            self._bit(":AER?")
            if self.clip_query:
                self._write(":ACQuire:ADC:CLIPped:CLEar")
            self._write(":SINGle")
            deadline = time.monotonic() + self.timeout
            while time.monotonic() < deadline:
                if self._bit(":AER?"):
                    self._errors()
                    self.armed = True
                    return dict(
                        capture_id=capture_id,
                        armed=True,
                        evidence="fresh AER=1 after SINGLE",
                    )
                time.sleep(0.03)
            self._write(":STOP")
            raise TimeoutError("scope arm was not confirmed")

    def single(self, timeout=None, poll_interval=0.1):
        """Explicit standalone single acquisition. Polls ADER even for AUTO sweep."""
        timeout = self.timeout if timeout is None else scpi.positive(timeout)
        if not 0 < timeout <= 120 or not 0.01 <= poll_interval <= 1:
            raise ValueError("invalid acquisition deadline or poll interval")
        with self._operation():
            self.armed = self.complete = False
            self._identity()
            if not self._bit(":STOP;*OPC?"):
                raise ValueError("scope STOP unconfirmed")
            self._bit(":ADER?")
            self._write(":SINGle")
            self._errors()
            deadline = time.monotonic() + timeout
            while time.monotonic() < deadline:
                if self._bit(":ADER?"):
                    if not self._bit("*OPC?"):
                        raise ValueError("scope acquisition unconfirmed")
                    self._errors()
                    return dict(
                        acquisition_state="COMPLETED",
                        completion_verified=True,
                        external_trigger_verified=False,
                        trigger_sweep_reply=self._query(":TRIGger:SWEep?"),
                    )
                time.sleep(min(poll_interval, max(0, deadline - time.monotonic())))
            self._write(":STOP")
            self._errors()
            raise TimeoutError("scope single acquisition not completed")

    def is_complete(self):
        with self._operation():
            if not self.armed:
                raise RuntimeError("no armed capture")
            if not self.complete and self._bit(":ADER?"):
                if not self._bit("*OPC?"):
                    raise RuntimeError("scope completion unconfirmed")
                self._errors()
                self.complete = True
            return self.complete

    def cancel(self):
        with self._state:
            self.armed = self.complete = False
            self._generation += 1
            if self._inflight or not self._io:
                self._retire()
            else:
                try:
                    self._io.write(":STOP")
                except Exception:
                    self._retire()
                    raise

    def _one_channel(self, ch, optional):
        self._write(f":WAVeform:SOURce CHANnel{ch}")
        pre = self._query(":WAVeform:PREamble?")
        fields = pre.strip().split(",")
        if len(fields) >= 3 and scpi.finite(fields[2]) == 0:
            err = self._errors((0, 41))
            if optional:
                return None, dict(
                    channel=ch,
                    reason="no points in retained record",
                    preamble=pre,
                    error_reply=err,
                )
            raise ValueError(f"CH{ch} has no waveform points")
        if (
            len(fields) < 24
            or scpi.finite(fields[0]) not in (1, 2)
            or scpi.finite(fields[1]) != 1
        ):
            raise ValueError("complete RAW BYTE/WORD preamble required")
        length = scpi.finite(fields[0]) * scpi.positive(fields[2])
        if not length.is_integer() or length > self.maximum:
            raise ValueError("preamble exceeds transfer bound")
        order = scpi.token(self._query(":WAVeform:BYTeorder?"))
        block, payload = self._call("block", ":WAVeform:DATA?", int(length))
        return decode_channel(ch, pre, order, block, payload), None

    def _capture(self, folder, capture_id, channels, fresh):
        import hdf5storage
        import numpy as np

        channels = list(channels) if channels is not None else [self.signal_channel]
        if (
            not channels
            or channels[0] != self.signal_channel
            or len(set(channels)) != len(channels)
            or any(type(c) is not int or not 1 <= c <= self.count for c in channels)
        ):
            raise ValueError(
                "capture must start with the configured signal channel, with no duplicates"
            )
        file = Path(folder) / "raw_scope.mat"
        if file.exists():
            raise FileExistsError(file)
        identity = self._identity()
        source = self._query(":WAVeform:SOURce?")
        fmt = scpi.token(self._query(":WAVeform:FORMat?"))
        if not re.fullmatch(r"CHAN(?:NEL)?[1-8]|CH[1-8]", source, re.I) or fmt not in (
            "BYTE",
            "WORD",
            "ASC",
            "ASCII",
        ):
            raise ValueError("unexpected waveform source or transfer format")
        records, unavailable = [], []
        try:
            if fmt in ("ASC", "ASCII"):
                self._write(":WAVeform:FORMat WORD")
            config = {
                name: self._query(query)
                for name, query in (
                    ("sample_rate_reply", ":ACQuire:SRATe?"),
                    ("acquire_points_reply", ":ACQuire:POINts?"),
                    ("timebase_scale_reply", ":TIMebase:SCALe?"),
                    ("trigger_sweep_reply", ":TRIGger:SWEep?"),
                )
            }
            for ch in channels:
                record, missing = self._one_channel(ch, ch != self.signal_channel)
                if missing:
                    unavailable.append(missing)
                else:
                    records.append(record)
            self._errors()
        finally:
            with self._state:
                can_restore = (
                    self._io is not None and self._generation == self._local.generation
                )
            if can_restore:
                self._write(":WAVeform:SOURce " + source)
                if fmt in ("ASC", "ASCII"):
                    self._write(":WAVeform:FORMat " + fmt)
        first = records[0]
        bw = self._bandwidth(first)
        saved = dict(
            identity=identity,
            capture_id=capture_id,
            settings=config,
            channels=records,
            evidence_kind="mock" if self._mock else "measured",
            profile=self.model,
            signal_channel=self.signal_channel,
            analog_bandwidth_hz=bw["effective_hz"],
            bandwidth_verified=bw["verified"],
            bandwidth=bw,
            completion_verified=fresh,
            download_verified=True,
            utc=dt.datetime.now(dt.timezone.utc).isoformat(),
            acquisition_origin="fresh_single" if fresh else "existing_scope_record",
            completion_marker="fresh AER, ADER and OPC"
            if fresh
            else "existing instrument record",
            original_source=source,
            original_transfer_format=fmt,
            output_file=str(file),
            cross_channel_record_synchronization_verified=False,
            unavailable_channels=unavailable,
            nominal_bandwidth_hz=self.nominal,
            clipping_check="not verified",
        )
        if self.model == "DSOZ592A":
            for row in records:
                row["record_evidence"] = record_evidence(row)
            ev = first["record_evidence"]
            if ev["bandwidth_verified"]:
                saved["analog_passband_hz"] = ev["passband_hz"]
            if ev["clipping_known"]:
                saved.update(
                    raw_word_clipped_status=ev["clipped_status"],
                    clipped=bool(ev["clipped_status"]),
                    clipping_check="RAW WORD markers in downloaded record",
                )
        if fresh and self.clip_query:
            flags = [
                scpi.finite(self._query(f":CHANnel{ch}:ADC:CLIPped?"))
                for ch in range(1, self.count + 1)
            ]
            if any(v not in (0, 1, 2, 3) for v in flags):
                raise ValueError("invalid ADC clipping status")
            self._errors()
            saved.update(
                adc_clipped_status=flags,
                clipped=bool(flags[self.signal_channel - 1]),
                clipping_check="latched since fresh acquisition",
            )
        self._check()

        def save(target):
            # The released archive uses a 1-by-N cell row of channel structs;
            # each channel keeps column vectors for voltage, time and raw codes.
            archived_rows = []
            for record in records:
                row = {
                    name: value.reshape(-1, 1)
                    if isinstance(value, np.ndarray) and value.ndim == 1
                    else value
                    for name, value in record.items()
                }
                if "record_evidence" in row:
                    ev = dict(row["record_evidence"])
                    if "passband_hz" in ev:
                        ev["passband_hz"] = np.asarray(
                            ev["passband_hz"], dtype=float
                        ).reshape(1, -1)
                    row["record_evidence"] = ev
                archived_rows.append(row)
            data = dict(
                saved, channels=np.asarray(archived_rows, dtype=object).reshape(1, -1)
            )
            for key in ("analog_passband_hz", "adc_clipped_status"):
                if key in data:
                    data[key] = np.asarray(data[key], dtype=float).reshape(1, -1)
            if "passband_hz" in bw:
                data["bandwidth"] = dict(
                    bw, passband_hz=np.asarray(bw["passband_hz"]).reshape(1, -1)
                )
            keys = ("channel", "reason", "preamble", "error_reply")
            missing = np.empty(
                (1, len(unavailable)), dtype=[(name, object) for name in keys]
            )
            for i, item in enumerate(unavailable):
                missing[0, i] = tuple(item[name] for name in keys)
            data["unavailable_channels"] = missing
            hdf5storage.savemat(
                target,
                {"capture": data},
                format="7.3",
                oned_as="row",
                store_python_metadata=False,
                truncate_existing=True,
            )
            self._check()

        _publish(file, save)
        origin = ("MOCK_SCOPE" if self._mock else "REAL_SCOPE") + (
            "" if fresh else "_CURRENT"
        )
        return dict(
            time_s=first["time_s"],
            voltage_v=first["voltage_v"],
            raw_samples=first["raw_codes"],
            raw_file=str(file),
            sample_rate_hz=1 / first["axis_interval_s"],
            source=origin,
            capture_id=capture_id,
            metadata=saved,
            preamble=first["preamble"],
            scope_identity=identity,
            nominal_bandwidth_hz=self.nominal,
            signal_channel=self.signal_channel,
            completion_verified=fresh,
            download_verified=True,
            unavailable_channels=unavailable,
        )

    def read_current(self, folder, capture_id, channels=None):
        with self._operation():
            self.armed = self.complete = False
            return self._capture(folder, _record_id(capture_id), channels, False)

    def read_fresh(self, folder, channels=None):
        with self._operation():
            if not (self.armed and self.complete):
                raise RuntimeError("no evidence for this acquisition")
            try:
                return self._capture(folder, self.capture_id, channels, True)
            finally:
                self.armed = self.complete = False

    def screenshot(self, path):
        from PIL import Image
        import io

        path = Path(path)
        if path.suffix.lower() != ".png" or path.exists():
            raise ValueError("screenshot requires a new .png file")
        with self._operation():
            self._identity()
            _, data = self._call(
                "block",
                ":DISPlay:DATA? PNG,SCReen,ON,NORMal",
                min(self.maximum, 16 << 20),
            )
            with Image.open(io.BytesIO(data)) as pic:
                if pic.format != "PNG":
                    raise ValueError("invalid screenshot format")
                pic.load()
                size = pic.size
            self._errors()
            _publish(path, lambda tmp: tmp.write_bytes(data))
            return dict(
                screenshot_file=str(path),
                image_width=size[0],
                image_height=size[1],
                acquisition_completion_verified=False,
            )
