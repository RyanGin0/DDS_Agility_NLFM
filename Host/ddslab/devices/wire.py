"""DPD1 requests and validated replies used by the shipped compact LAB2 ABI."""

import math
import socket
import struct
import time
import zlib

MAX_PAYLOAD = 586368
U32 = struct.Struct("<I")
HEADER = struct.Struct("<4s4BHH5I")


def endpoint(host, port, timeout):
    if (
        not isinstance(host, str)
        or not host
        or any(c.isspace() or ord(c) < 32 for c in host)
    ):
        raise ValueError("invalid device address")
    if type(port) is not int or not 1 <= port <= 65535:
        raise ValueError("invalid TCP port")
    if not math.isfinite(timeout) or timeout <= 0:
        raise ValueError("invalid timeout")
    return host, port


def frame(kind, tx, payload=b"", header=32, flags=1):
    raw = bytearray(header)
    HEADER.pack_into(
        raw,
        0,
        b"DPD1",
        1,
        0,
        kind,
        flags,
        header,
        0,
        tx,
        len(payload),
        zlib.crc32(payload),
        0,
        0,
    )
    U32.pack_into(raw, 24, zlib.crc32(raw))
    return bytes(raw) + payload


def control(kind, tx, operation, epoch, packet=b""):
    data = bytearray(packet or frame(kind, tx, header=256))
    if not packet:
        for offset, value in {
            32: 0x504C4E31,
            36: 3,
            64: 1,
            68: 1,
            128: 64,
            132: 16,
            140: 128,
            144: 1,
            148: 2500,
            152: 16,
            156: 16,
            168: 400000000,
            188: 1,
            192: 104,
            196: 64,
            200: 88,
            204: 23,
        }.items():
            U32.pack_into(data, offset, value)
        struct.pack_into("<Q", data, 160, 6400000000)
    data[5] = 1
    data[6] = kind
    U32.pack_into(data, 12, tx)
    struct.pack_into("<II", data, 48, operation, epoch)
    U32.pack_into(data, 24, 0)
    U32.pack_into(data, 24, zlib.crc32(data[:256]))
    return bytes(data)


def cw_packet(tx, epoch, args):
    command = [0x43575132, epoch, *args, *([0] * (32 - len(args)))]
    return frame(0x1B, tx, struct.pack("<34I", *command))


def decode_response(raw, tx):
    if len(raw) < 32:
        raise ValueError("truncated DPD1 header")
    magic, major, minor, kind, _, size, reserved, txn, length, crc, head_crc, status = (
        HEADER.unpack_from(raw)
    )
    if (
        (magic, major, size, reserved, txn) != (b"DPD1", 1, 32, 0, tx)
        or minor not in (0, 1)
        or length > MAX_PAYLOAD
        or len(raw) != 32 + length
    ):
        raise ValueError("DPD1 identity or length mismatch")
    head = bytearray(raw[:32])
    head[24:28] = bytes(4)
    if zlib.crc32(head) != head_crc or zlib.crc32(raw[32:]) != crc:
        raise ValueError("DPD1 CRC mismatch")
    return kind, status, raw[32:]


def receive(sock, count, deadline):
    data = bytearray()
    while len(data) < count:
        left = deadline - time.monotonic()
        if left <= 0:
            raise TimeoutError("device reply expired")
        sock.settimeout(left)
        chunk = sock.recv(min(count - len(data), 1 << 20))
        if not chunk:
            raise EOFError("device closed incomplete response")
        data.extend(chunk)
    return bytes(data)


def exchange(address, timeout, packet):
    with socket.create_connection(address, timeout) as sock:
        deadline = time.monotonic() + timeout
        sock.sendall(packet)
        head = receive(sock, 32, deadline)
        length = U32.unpack_from(head, 16)[0]
        if head[:4] != b"DPD1" or head[8:10] != b"\x20\x00" or length > MAX_PAYLOAD:
            raise ValueError("invalid DPD1 transport length")
        return head + receive(sock, length, deadline)


def hello(payload, expected):
    if len(payload) != 48:
        raise ValueError("expected compact ABI HELLO")
    (
        version,
        caps,
        capacity,
        lut,
        gem,
        phy,
        link,
        build,
        abi,
        rev,
        per_profile,
        total,
    ) = struct.unpack("<12I", payload)
    if expected != build:
        raise ValueError(
            f"板卡 PS build 0x{build:08X} 与选定固件 0x{expected:08X} 不符"
        )
    if (
        version != 65536
        or caps & 0x317 != 0x317
        or capacity < 524288
        or lut < 65536
        or abi != 0x56313038
        or rev != 0x30003
        or per_profile < 128
        or total < 256
    ):
        raise ValueError("incompatible HELLO capabilities/ABI")
    return dict(
        build_id=build,
        capabilities=caps,
        abi_id=abi,
        abi_version=rev,
        link_Mbps=link,
        gem=gem,
        phy=phy,
        max_segments_per_profile=per_profile,
        schema3_available=True,
        lab_compact_available=True,
        build_id_bound=True,
        supported_waveforms=["CW", "LFM", "NLFM"],
        nlfm_shapes=["quadratic"],
        waveform_group_switch_available=bool(caps & 32),
        switch_policies=[],
        max_independent_width_us=500,
        max_agile_width_us=0,
        max_paired_groups=1,
        mode_change_requires_reload=True,
        max_segments_total=total,
        bitstream_verified=False,
        hardware_or_rf_acceptance=False,
    )


def timestamp(words, i):
    return words[i] | words[i + 1] << 32


def plan_status(payload):
    if len(payload) != 256:
        raise ValueError("missing compact ABI hardware snapshot")
    words = struct.unpack("<64I", payload)
    if words[15]:
        raise ValueError("nonzero reserved status word")
    st = dict(
        zip(
            "boot_epoch operation_id plan_id ram_generation publish_generation active_generation "
            "apply_count run_state ram_state sealed dirty last_error elapsed_ms".split(),
            words,
        )
    )
    s = words[16:]
    st.update(
        mode=words[13] & 65535,
        active_profile_id=words[13] >> 16,
        base_coeff_fault=words[14] & 65535,
        correction_lut_fault=words[14] >> 16,
        hardware_snapshot=s,
        hardware_operation_id=s[7],
        first_new_operation_id=s[16],
        hardware_running=bool(s[4]),
        hardware_fault=bool(s[5] or s[6]),
        hardware_sealed=bool(s[17]),
        hardware_status=s[8],
        command_status=s[31],
        schema=3,
        hardware_schema=s[32],
        armed=s[19],
        armed_target_descriptor_id=s[33],
        armed_operation_id=s[34],
        armed_generation=s[35],
        active_channel0_id=s[2],
        active_channel1_id=s[20],
        first_valid_lane=s[21:23],
        last_valid_lane=s[23:25],
        accepted_external_count=s[27],
        rejected_external_count=s[28],
        synchronized_trigger_cycle=timestamp(s, 25),
        waveform_generation_cycle=timestamp(s, 29),
        accept_cycle=timestamp(s, 9),
        last_old_cycle=timestamp(s, 11),
        first_new_cycle=timestamp(s, 13),
        timing_operation_id=s[15],
        snapshot_cycle=timestamp(s, 36),
        manager_run_state=st["run_state"],
        manager_sealed=st["sealed"],
        manager_dirty=st["dirty"],
    )
    st["timing_valid"] = (
        not (s[8] or s[5] or s[6] or words[14])
        and 0 < s[15] == s[16] == s[7]
        and st["first_new_cycle"] >= st["accept_cycle"]
    )
    st["sealed"] = bool(st["sealed"] and s[17])
    st["dirty"] = bool(st["dirty"] or not s[17])
    if st["hardware_fault"]:
        st["run_state"] = 3
    elif st["run_state"] != 2 and not st["hardware_running"]:
        st["run_state"] = 0
    st["preloaded"] = st["sealed"] and not (st["dirty"] or st["hardware_fault"])
    st["effective"] = (
        st["preloaded"] and bool(s[4]) and 0 < st["ram_generation"] == s[3]
    )
    if st["hardware_fault"]:
        st["configuration_state"] = "FAULT_RELOAD_REQUIRED"
    elif st["effective"]:
        st["configuration_state"] = "EFFECTIVE"
    else:
        st["configuration_state"] = "PRELOADED" if st["preloaded"] else "NOT_PRELOADED"
    return st


def hop_status(payload):
    w = struct.unpack("<64I", payload)
    if w[31] or w[40] != 0x43575132 or w[53:55] != (256, 256) or w[55] & 7 != 7:
        raise ValueError("CWQ2 command rejected or ABI mismatch")
    running = w[0] == 3 and bool(w[4])
    timing = bool(w[15] and w[15] == w[16] == w[44] and not w[5])
    return dict(
        mode=w[0],
        epoch=w[45],
        boot_epoch=w[45],
        preloaded=w[0] == 3 and bool(w[17]),
        running=running,
        hardware_running=running,
        fault=bool(w[5]),
        hardware_fault=bool(w[5]),
        ready=bool(running and w[43] and not w[5]),
        safe_idle=bool(w[18]),
        sequence_index=(w[41] + 1) & 0xFFFFFFFF,
        point_index=(w[42] + 1) & 0xFFFFFFFF,
        accepted=w[27],
        rejected=w[28],
        event_id=w[44],
        confirmed_event_id=w[16],
        input_cycle=timestamp(w, 25),
        first_output_cycle=timestamp(w, 13),
        timing_valid=timing,
        hop_mode="random" if w[46] else "sequence",
        point_count=w[47],
        sequence_length=w[48],
        random_seed=w[49],
        rng_state=w[52],
        waiting_first_trigger=bool(running and w[50]),
        has_current=bool(w[51]),
        effective=bool(running and w[51] and timing),
        max_points=w[53],
        max_codes=w[54],
        raw=w,
    )
