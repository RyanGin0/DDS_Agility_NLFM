"""Bounded Infiniium transport and model-validated configuration operations."""

import math
import re
import socket
import time

from .wire import receive

PROFILES = {
    "UXR0134A": (4, 13e9, ("DC50",)),
    "DSOZ592A": (2, 59e9, ("DC50",)),
    "EXR258A": (8, 2.5e9, ("DC50", "DC", "AC")),
}


def descriptor(model, profile):
    known = PROFILES.get(model)
    if known is None:
        required = (
            "scope_driver",
            "scope_channel_count",
            "scope_nominal_bandwidth_hz",
            "scope_input_modes",
        )
        if not re.fullmatch(r"[A-Z0-9][A-Z0-9._-]*", model) or any(
            k not in profile for k in required
        ):
            raise ValueError(f"缺少示波器 {model} 的驱动能力描述")
        known = (
            profile["scope_channel_count"],
            profile["scope_nominal_bandwidth_hz"],
            profile["scope_input_modes"],
        )
    count = profile.get("scope_channel_count", known[0])
    nominal = positive(profile.get("scope_nominal_bandwidth_hz", known[1]))
    modes = profile.get("scope_input_modes", known[2])
    modes = tuple(
        canonical(x) for x in (modes.split(",") if isinstance(modes, str) else modes)
    )
    if (
        profile.get("scope_driver", "keysight_infiniium") != "keysight_infiniium"
        or type(count) is not int
        or not 1 <= count <= 8
        or not modes
        or not set(modes) <= {"DC50", "DC", "AC"}
    ):
        raise ValueError("unsupported instrument profile")
    clip = bit(profile.get("scope_clip_query", model == "UXR0134A"))
    bandwidth = bit(profile.get("scope_bandwidth_query", model == "UXR0134A"))
    if model == "DSOZ592A" and (
        count != 2 or nominal > 59e9 or modes != ("DC50",) or clip or bandwidth
    ):
        raise ValueError("incompatible DSOZ592A capabilities")
    return count, nominal, modes, clip, bandwidth


class Scpi:
    def __init__(self, address, timeout):
        self.sock = socket.create_connection(address, timeout)
        self.timeout = timeout

    def close(self):
        try:
            self.sock.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        self.sock.close()

    def write(self, command):
        if not command or any(c in command for c in "\x00\r\n"):
            raise ValueError("invalid SCPI command")
        self.sock.settimeout(self.timeout)
        self.sock.sendall(command.encode("ascii") + b"\n")

    def query(self, command):
        self.write(command)
        deadline = time.monotonic() + self.timeout
        line = bytearray()
        while len(line) < 65536:
            char = receive(self.sock, 1, deadline)
            if char == b"\n":
                return line.decode("ascii").strip()
            line.extend(char)
        raise ValueError("oversized SCPI line")

    def block(self, command, maximum):
        self.write(command)
        deadline = time.monotonic() + self.timeout
        return ieee_block(lambda n: receive(self.sock, n, deadline), maximum)


def ieee_block(read, maximum):
    prefix = read(2)
    if len(prefix) != 2 or prefix[:1] != b"#" or not b"1" <= prefix[1:] <= b"9":
        raise ValueError("expected definite IEEE block")
    n_digits = int(prefix[1:])
    digits = read(n_digits)
    if len(digits) != n_digits or not digits.isdigit() or int(digits) > maximum:
        raise ValueError("invalid IEEE block length")
    data = read(int(digits))
    if len(data) != int(digits):
        raise ValueError("truncated IEEE block")
    tail = read(1)
    if tail == b"\r":
        tail += read(1)
    if tail not in (b"\n", b"\r\n"):
        raise ValueError("missing block terminator")
    return prefix + digits + data + tail, data


def token(text):
    return re.sub(r"^:[^\s]+\s+", "", str(text).strip().upper())


def canonical(value):
    s = token(value).replace("CHANNEL", "CHAN")
    return {
        "POSITIVE": "POS",
        "NEGATIVE": "NEG",
        "EITHER": "EITH",
        "TRIGGERED": "TRIG",
        "DCFIFTY": "DC50",
        "ON": "1",
        "OFF": "0",
        "RTIME": "RTIM",
        "LSBFIRST": "LSBF",
        "NORMAL": "NORM",
        "HSENSITIVITY": "HSEN",
    }.get(s, s)


def finite(value):
    value = float(token(value))
    if not math.isfinite(value):
        raise ValueError("expected finite numeric value")
    return value


def positive(value):
    value = finite(value)
    if value <= 0:
        raise ValueError("positive numeric value required")
    return value


def bit(value):
    if isinstance(value, bool):
        return value
    value = finite(value)
    if value not in (0, 1):
        raise ValueError("expected binary instrument state")
    return bool(value)


def setting_commands(settings, model, channel_count=None, input_modes=None):
    count, _, modes = PROFILES.get(model, (channel_count, None, input_modes))
    count = channel_count or count
    modes = modes if input_modes is None else input_modes
    commands = []

    def add(cmd, value):
        arg = f"{value:.17g}" if isinstance(value, (int, float)) else value
        commands.append((f"{cmd} {arg}", f"{cmd}?", value))

    for name, cmd, cast in (
        ("timebase_scale_s", ":TIMebase:SCALe", positive),
        ("timebase_position_s", ":TIMebase:POSition", finite),
    ):
        if name in settings:
            add(cmd, cast(settings[name]))
    enabled = {}
    for row in settings.get("channels", []):
        ch = row["channel"]
        if type(ch) is not int or not 1 <= ch <= count or ch in enabled:
            raise ValueError("invalid or duplicate channel")
        enabled[ch] = bit(row["display"]) if "display" in row else None
        prefix = f":CHANnel{ch}:"
        if enabled[ch] is not None:
            add(prefix + "DISPlay", int(enabled[ch]))
        if "scale_v" in row:
            add(prefix + "SCALe", positive(row["scale_v"]))
        if "offset_v" in row:
            add(prefix + "OFFSet", finite(row["offset_v"]))
        if "coupling" in row:
            if canonical(row["coupling"]) not in modes:
                raise ValueError("unsupported input mode")
            add(prefix + "INPut", canonical(row["coupling"]))
    if "trigger" in settings:
        trig = settings["trigger"]
        source, slope, sweep = (
            canonical(trig[k]) for k in ("source", "slope", "sweep")
        )
        if source not in ["AUX", *(f"CHAN{i}" for i in range(1, count + 1))]:
            raise ValueError("invalid trigger source")
        if slope not in ("POS", "NEG", "EITH") or sweep not in ("AUTO", "TRIG"):
            raise ValueError("invalid edge slope or sweep")
        level = finite(trig["level_v"])
        add(":TRIGger:MODE", "EDGE")
        add(":TRIGger:EDGE:SOURce", source)
        add(":TRIGger:EDGE:SLOPe", slope)
        commands.append(
            (
                f":TRIGger:LEVel {source},{level:.17g}",
                f":TRIGger:LEVel? {source}",
                level,
            )
        )
        add(":TRIGger:SWEep", sweep)
        if "hysteresis" in trig:
            hyst = canonical(trig["hysteresis"])
            if hyst not in ("NORM", "HSEN"):
                raise ValueError("invalid trigger hysteresis")
            add(":TRIGger:HYSTeresis", hyst)
    if bit(settings.get("raw_acquisition", False)):
        rate = positive(settings["sample_rate_hz"])
        if model == "DSOZ592A" and rate > (
            160e9 if enabled == {1: True, 2: False} else 80e9
        ):
            raise ValueError("DSOZ592A memory channel sample-rate limit exceeded")
        points = settings["acquire_points"]
        auto = str(points).upper() == "AUTO"
        if not auto and (
            not 128 <= finite(points) <= 100000000 or not float(points).is_integer()
        ):
            raise ValueError("invalid manual memory depth")
        for cmd, value in (
            (":ACQuire:MODE", "RTIMe"),
            (":ACQuire:INTerpolate", 0),
            (":ACQuire:SRATe", rate),
            (":ACQuire:POINts:AUTO", int(auto)),
        ):
            add(cmd, value)
        if not auto:
            add(":ACQuire:POINts", int(points))
        add(":WAVeform:FORMat", "WORD")
        add(":WAVeform:BYTeorder", "LSBFIRST")
    if not commands:
        raise ValueError("no supported scope settings")
    return commands


def verify(reply, expected, query):
    if isinstance(expected, (int, float)):
        actual = finite(reply)
        if query in (":ACQuire:SRATe?", ":TIMebase:SCALe?", ":ACQuire:POINts?"):
            ok = actual > 0 and (query != ":ACQuire:POINts?" or actual.is_integer())
        else:
            ok = math.isclose(expected, actual, rel_tol=1e-6, abs_tol=1e-15)
    else:
        ok = canonical(reply) == canonical(expected)
    if not ok:
        raise ValueError(f"{query}: requested {expected}, received {reply}")
