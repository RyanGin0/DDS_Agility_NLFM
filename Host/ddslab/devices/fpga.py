"""Stateful, identity-bound LAB2 controller. Mutations are sent at most once."""

import contextlib
import socket
import struct
import threading
import time

from . import wire


class Rejected(RuntimeError):
    def __init__(self, code):
        self.code = code
        super().__init__(f"PS 拒绝命令，状态 {code}")


class UnknownOutcome(RuntimeError):
    """No matching terminal receipt. Never automatically replay the command."""


class FpgaAdapter:
    def __init__(self, host, port, expected_build_id, timeout=5, *, exchange=None):
        self.address = wire.endpoint(host, port, timeout)
        self.expected_build_id = (
            int(expected_build_id, 0)
            if isinstance(expected_build_id, str)
            else expected_build_id
        )
        if (
            type(self.expected_build_id) is not int
            or not 0 < self.expected_build_id <= 0xFFFFFFFF
        ):
            raise ValueError("select a nonzero PS build ID")
        self._live_transport = exchange is None
        self.exchange = exchange or (
            lambda packet: wire.exchange(self.address, timeout, packet)
        )
        self.connected = self.unknown = self.is_hop = False
        self._plan = self._pending = self.receipt = None
        self._tx = self._op = 1
        self._epoch = self._generation = 0
        self._busy = threading.Lock()
        self._wire = threading.RLock()
        self._local = threading.local()

    @contextlib.contextmanager
    def _operation(self, *, emergency=False):
        if not emergency and not self._busy.acquire(False):
            raise RuntimeError("FPGA operation in progress")
        if emergency:
            self._generation += 1
        self._local.generation = self._generation
        try:
            yield
        except Exception:
            if self._local.generation == self._generation:
                self.connected = False
            raise
        finally:
            if not emergency:
                self._busy.release()

    def _check(self):
        if self._local.generation != self._generation:
            raise RuntimeError("superseded FPGA operation")

    def _next_tx(self):
        if self._tx >= 0xFFFFFFFF:
            raise OverflowError("transaction IDs exhausted")
        self._tx += 1
        return self._tx - 1

    def _reply(self, packet, expected, size=256):
        self._check()
        (tx,) = struct.unpack_from("<I", packet, 12)
        raw = self.exchange(packet)
        self._check()
        kind, code, data = wire.decode_response(raw, tx)
        if code:
            if kind != 0xFF or len(data) != 16 or wire.U32.unpack_from(data)[0] != code:
                raise ValueError("untrustworthy FPGA rejection")
            raise Rejected(code)
        if kind != expected or len(data) != size:
            raise ValueError(f"unexpected FPGA reply 0x{kind:02X} ({len(data)} bytes)")
        return data

    def _hello(self):
        with self._wire:
            payload = self._reply(wire.frame(1, 1, flags=0), 0x81, 48)
            self.identity = wire.hello(payload, self.expected_build_id)
            return self.identity

    def _status(self):
        with self._wire:
            packet = wire.control(0x16, self._next_tx(), self._op, 0)
            st = wire.plan_status(self._reply(packet, 0x97))
            if self._epoch and st["boot_epoch"] != self._epoch:
                self._plan = self._pending = None
                self.unknown = True
                if self.receipt:
                    self.receipt.update(
                        received=False, basis="IDENTITY_CHANGED", outcome="UNKNOWN"
                    )
            self._epoch = st["boot_epoch"]
            self._op = max(self._op, st["operation_id"] + 1)
            if self._op >= 0xFFFFFFFF:
                raise OverflowError("operation IDs exhausted")
            if self._pending and self._pending[0] == st["operation_id"]:
                _, kind, plan = self._pending
                self.receipt.update(received=True, basis="PS_STATUS_OPERATION")
                stopped = not st["hardware_running"] and st["run_state"] == 0
                success = {
                    0x17: stopped,
                    0x13: stopped and st["preloaded"],
                    0x14: st["effective"],
                    0x15: st["effective"],
                }[kind]
                if st["run_state"] != 2 and (
                    st["last_error"] or (success and not st["dirty"])
                ):
                    self.unknown = False
                    self._pending = None
                    self.receipt["outcome"] = (
                        "REJECTED" if st["last_error"] else "CONFIRMED"
                    )
                    if not st["last_error"] and plan:
                        self._plan = plan
            if not self.unknown and not st["preloaded"]:
                self._plan = None
            return st

    def _cw(self, args, epoch):
        with self._wire:
            self._check()
            if args[0] != 9 and not epoch:
                raise RuntimeError("missing CWQ2 boot epoch")
            mutate = args[0] != 9
            tx = self._next_tx()
            if mutate:
                self.unknown = True
                self._pending = None
                self.receipt = dict(
                    received=False,
                    basis="NONE",
                    outcome="UNKNOWN",
                    boot_epoch=epoch,
                    transaction_id=tx,
                    build_id=self.expected_build_id,
                    cw_command=args[0],
                )
            try:
                data = self._reply(wire.cw_packet(tx, epoch, args), 0x9B)
                st = wire.hop_status(data)
                if epoch and epoch != st["epoch"]:
                    raise ValueError("CWQ2 epoch changed")
            except Rejected as exc:
                if mutate and exc.code not in (21, 27):
                    self.unknown = False
                    self.receipt.update(outcome="REJECTED")
                raise
            if mutate:
                self.unknown = False
                self.receipt.update(
                    received=True, basis="CWQ2_ACK", outcome="CONFIRMED"
                )
            return st

    def _read(self):
        self._hello()
        if self.is_hop:
            return self._cw([9], 0)
        try:
            return self._status()
        except Rejected as exc:
            if exc.code != 53:  # Production PS has an active CWQ2 owner.
                raise
            hop = self._cw([9], 0)
            if hop["mode"] != 3:
                raise
            self.is_hop = True
            return hop

    def _result(self, st):
        self._check()
        if st["hardware_fault"]:
            raise RuntimeError("FPGA hardware reports a fault; verify STOP and reload")
        return dict(
            **st,
            status=st.copy(),
            hello=self.identity.copy(),
            unknown_outcome=self.unknown,
            receipt=self.receipt.copy() if self.receipt else None,
        )

    def _wait_service(self, budget):
        deadline = time.monotonic() + budget
        error = None
        while time.monotonic() < deadline:
            self._check()
            try:
                with socket.create_connection(
                    self.address, max(0.01, min(0.5, deadline - time.monotonic()))
                ):
                    return
            except OSError as exc:
                error = exc
            time.sleep(min(0.15, max(0, deadline - time.monotonic())))
        raise TimeoutError(f"FPGA TCP service unavailable at {self.address}") from error

    def boot(self, boot_callback, timeout=60):
        """Explicit operator callback followed by read-only discovery; connect never boots."""
        if not callable(boot_callback) or not 0 < timeout <= 3600:
            raise ValueError("explicit boot callback and bounded timeout required")
        with self._operation():
            self.connected = False
            self._plan = self._pending = None
            self.is_hop = False
            boot_callback()
            deadline = time.monotonic() + timeout
            while time.monotonic() < deadline:
                try:
                    out = self._result(self._read())
                    self.connected = True
                    return out
                except (OSError, EOFError):
                    time.sleep(min(0.1, max(0, deadline - time.monotonic())))
            raise TimeoutError("boot callback completed without verified FPGA service")

    def connect(self):
        with self._operation():
            if self._live_transport:
                self._wait_service(8)
            out = self._result(self._read())
            self.connected = True
            return out

    def disconnect(self):
        self._generation += 1
        self.connected = False

    def status(self):
        with self._operation():
            return self._result(self._read())

    def _ordinary(self, kind, plan=b""):
        with self._wire:
            self._check()
            if not self._epoch:
                raise RuntimeError("missing verified boot epoch")
            tx, op = self._next_tx(), self._op
            self._op += 1
            packet = wire.control(kind, tx, op, self._epoch, plan)
            self._pending = (op, kind, plan)
            self.unknown = True
            self.receipt = dict(
                received=False,
                basis="NONE",
                outcome="UNKNOWN",
                operation_id=op,
                transaction_id=tx,
                build_id=self.expected_build_id,
                boot_epoch=self._epoch,
            )
            try:
                expected = {0x13: 0x94, 0x14: 0x95, 0x15: 0x95, 0x17: 0x96}[kind]
                words = struct.unpack("<8I", self._reply(packet, expected, 32))
                if words[0] != op or (
                    plan
                    and (
                        words[1] != wire.U32.unpack_from(plan, 40)[0]
                        or words[2] == 0
                        or words[6] & 65535 != wire.U32.unpack_from(plan, 172)[0]
                    )
                ):
                    raise ValueError(
                        "operation, storage, mode or plan receipt mismatch"
                    )
            except Rejected as exc:
                if exc.code not in (21, 27):
                    self._pending = None
                    self.unknown = False
                    self.receipt.update(outcome="REJECTED")
                raise
            except Exception as exc:
                raise UnknownOutcome(
                    f"FPGA 命令结果未知，查询状态或显式停止：{exc}"
                ) from exc
            self._pending = None
            self.unknown = False
            self.receipt.update(
                received=True, basis="TERMINAL_ACK", outcome="CONFIRMED"
            )
            if plan:
                self._plan = plan

    def _nyquist(self, zones):
        with self._wire:
            self._check()
            if not self.identity["capabilities"] & 8:
                raise RuntimeError("selected firmware lacks Nyquist control")
            self._plan = self._pending = self.receipt = None
            self.unknown = True
            req = wire.frame(0x11, self._next_tx(), struct.pack("<2I", *zones))
            ack = struct.unpack("<4I", self._reply(req, 0x92, 16))
            if tuple(zones) != ack[:2] or ack[3] != 1:
                raise UnknownOutcome("Nyquist safe-idle or zone readback mismatch")
            self.unknown = False

    def _ensure_ready(self):
        if not self.connected:
            raise RuntimeError("connect and verify FPGA first")
        self._hello()
        if self.unknown:
            raise UnknownOutcome("resolve previous operation or explicitly STOP")

    @staticmethod
    def _validate_plan(packet, zones):
        from waveform_compiler.protocol import unpack

        tables = unpack(packet)
        values = struct.unpack_from("<II", packet, 64)
        if (
            any(z not in (1, 2) for z in values)
            or tuple(zones) != values
            or not wire.U32.unpack_from(packet, 204)[0] & 16
        ):
            raise ValueError("plan and requested compact ABI/Nyquist zones disagree")
        return tables

    def _load_plan(self, plan, zones, apply=False):
        if self.is_hop:
            st = self._cw([9], 0)
            if self._cw([1], st["epoch"])["hardware_running"]:
                raise UnknownOutcome("CWQ2 STOP unconfirmed")
            self.is_hop = False
        self._status()
        if self.unknown:
            raise UnknownOutcome("unresolved command or boot epoch change")
        self._ordinary(0x17)
        if self._status()["hardware_running"]:
            raise UnknownOutcome("STOP unconfirmed")
        self._nyquist(zones)
        self._status()
        if self.unknown:
            raise UnknownOutcome("boot epoch changed during preload")
        self._ordinary(0x15 if apply else 0x13, plan)
        st = self._status()
        if not st["preloaded"] or st["hardware_running"] != apply:
            raise UnknownOutcome("plan publication/running state unconfirmed")
        return st

    def preload(self, packet, zones=(1, 1)):
        self._validate_plan(packet, zones)
        with self._operation():
            self._ensure_ready()
            return self._result(self._load_plan(packet, zones))

    def generate(self, packet, zones=(1, 1)):
        self._validate_plan(packet, zones)
        with self._operation():
            self._ensure_ready()
            return self._result(self._load_plan(packet, zones, apply=True))

    def preload_hop(
        self, begin_command, point_commands, codes, neutral_packet, zones=(1, 1)
    ):
        points = [list(p) for p in point_commands]
        begin = list(begin_command)
        codes = list(codes)
        if (
            len(begin) != 5
            or begin[:3] != [32, len(codes), len(points)]
            or begin[3] not in (0, 1)
            or not 1 <= begin[4] <= 0xFFFFFFFF
            or not 1 <= len(points) <= 256
            or (begin[3] and (len(points) < 2 or codes))
            or (not begin[3] and not 1 <= len(codes) <= 256)
            or any(not 1 <= code <= len(points) for code in codes)
        ):
            raise ValueError("invalid CWQ2 table")
        for i, point in enumerate(points):
            if (
                len(point) != 8
                or point[:2] != [33, i]
                or point[2] not in (0, 1)
                or point[-1] > 65535
            ):
                raise ValueError("invalid CWQ2 point")
            struct.pack("<8I", *point)
        for code in codes:
            struct.pack("<I", code)
        wire.cw_packet(1, 1, begin)
        tables = self._validate_plan(neutral_packet, zones)
        if (
            tuple(zones) != (1, 1)
            or wire.U32.unpack_from(neutral_packet, 176)[0]
            or tables["lut"]
            or any(any(s[44:76]) for s in tables["segments"])
        ):
            raise ValueError(
                "neutral preload requires zero amplitude and disabled correction in zone one"
            )
        with self._operation():
            self._ensure_ready()
            self.is_hop = True
            epoch = self._cw([9], 0)["epoch"]
            self._cw([1], epoch)
            time.sleep(0.02)
            st = self._cw([9], epoch)
            if st["hardware_running"] or not st["safe_idle"]:
                raise UnknownOutcome("safe idle not confirmed")
            self.is_hop = False
            try:
                self._load_plan(neutral_packet, zones)
            finally:
                # Preserve the selected protocol for an explicit emergency STOP even
                # when ordinary neutral LOAD has no reply. No CW BEGIN follows a failure.
                if self._generation == self._local.generation:
                    self.is_hop = True
            self._plan = None
            self._cw(begin, epoch)
            for point in points:
                self._cw(point, epoch)
            for i, code in enumerate(codes):
                self._cw([34, i, code - 1], epoch)
            self._cw([35], epoch)
            st = self._cw([9], epoch)
            if not st["preloaded"] or st["hardware_running"]:
                raise UnknownOutcome("CWQ2 seal not confirmed")
            return self._result(st)

    def start(self):
        with self._operation():
            self._ensure_ready()
            if self.is_hop:
                st = self._cw([9], 0)
                if not st["preloaded"] or st["hardware_running"]:
                    raise ValueError("CWQ2 requires a sealed, stopped sequence")
                epoch = st["epoch"]
                self._cw([36], epoch)
                for _ in range(5):
                    time.sleep(0.001)
                    st = self._cw([9], epoch)
                    if st["ready"]:
                        break
                if not st["ready"]:
                    raise UnknownOutcome("CWQ2 armed/ready unconfirmed")
            else:
                st = self._status()
                if self.unknown or not self._plan or not st["preloaded"]:
                    raise ValueError("a confirmed local preload is required")
                self._ordinary(0x14, self._plan)
                st = self._status()
            if not st["hardware_running"]:
                raise UnknownOutcome("START unconfirmed")
            return self._result(st)

    def stop(self):
        with self._operation(emergency=True):
            st = self._read()
            if self.is_hop:
                st = self._cw([1], st["epoch"])
            else:
                self._ordinary(0x17)
                st = self._status()
            if st["hardware_running"]:
                raise UnknownOutcome("STOP unconfirmed")
            return self._result(st)
