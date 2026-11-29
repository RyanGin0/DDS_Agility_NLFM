"""Sample-aligned measured-link correction and its DPD1 correction image."""

from hashlib import sha256
import json
import math
from math import ceil
from pathlib import Path
import re
import struct
from zlib import crc32

import numpy as np
from scipy.io import loadmat

from .config import integer, mround, project_path

FS = 6.4e9
TAU = 2 * np.pi


def _simplify_mat(array):
    """Normalize the structured arrays returned by the MATLAB 7.3 reader."""
    if array.dtype.names:
        records = [
            {name: _simplify_mat(record[name]) for name in array.dtype.names}
            for record in array.ravel(order="F")
        ]
        return records[0] if array.size == 1 else records
    if array.dtype == object:
        return [_simplify_mat(v) for v in array.ravel(order="F")]
    return array.item() if array.size == 1 else array.squeeze()


def load_model(root, name):
    if not name:
        raise ValueError("Measured compensation requires an H model")
    name = str(name).replace("\\", "/")
    if name in {
        "source/models/dual_lo_lfm_compensation.mat",
        "app/source/models/dual_lo_lfm_compensation.mat",
    }:
        name = "@models/historical_duallo_shape_20261013.mat"
    if name.startswith(("@models/", "resources/models/")):
        key = "@models/" if name.startswith("@models/") else "resources/models/"
        path = (
            project_path(root, "models_dir", "app/resources/models") / name[len(key) :]
        )
    else:
        candidate = Path(root) / name
        path = candidate if candidate.is_file() else Path(root) / "app" / name
    # Bind the digest and decoded model to the same read, even when a model is replaced concurrently.
    from io import BytesIO

    raw = path.read_bytes()
    if raw.startswith(b"MATLAB 7.3 MAT-file"):
        # hdf5storage correctly decodes MATLAB complex arrays and references.
        # Keep a temporary snapshot so metadata and SHA-256 refer to the same bytes.
        import hdf5storage
        from tempfile import TemporaryDirectory

        with TemporaryDirectory() as directory:
            snapshot = Path(directory) / "model.mat"
            snapshot.write_bytes(raw)
            data = {
                k: _simplify_mat(v) for k, v in hdf5storage.loadmat(snapshot).items()
            }
    else:
        data = loadmat(BytesIO(raw), simplify_cells=True)
    q = data.get("quality", data.get("cfg", {}).get("quality"))
    if (
        not isinstance(q, dict)
        or not {"models", "mapping", "options", "target"} <= q.keys()
    ):
        raise ValueError(
            "MAT model requires quality.models, mapping, options and target"
        )
    mapping = q["mapping"]
    validate_mapping(mapping)
    if len(q["models"]) != 2:
        raise ValueError("Expected two measured channel models")
    q["model_sha256"] = sha256(raw).hexdigest()
    q["model_file"] = str(path.resolve())
    if "calibration" in data:
        q["calibration"] = data["calibration"]
    return q


def validate_mapping(mapping):
    if (
        mapping.get("schema"),
        mapping.get("sample_rate_hz"),
        mapping.get("word_rate_hz"),
        mapping.get("phase_reference", "dac_frame"),
    ) != ("LFM-FINAL-MAP-1", FS, 4e8, "dac_frame"):
        raise ValueError("Unsupported declared mapping or phase reference")
    if len(mapping["ch"]) != 2:
        raise ValueError("Expected two measured channel bindings")
    for i, ch in enumerate(mapping["ch"]):
        for label in (
            ch["physical_port"],
            mapping["link_id"],
            mapping["reference_plane"],
        ):
            if not label.strip() or re.search(
                r"\b(pending|tbd|replace|unknown)\b", label, re.I
            ):
                raise ValueError("Unidentified model binding")
        if (
            ch["logical_channel"] != i
            or ch["frequency_sign"] not in (-1, 1)
            or ch["phase_sign"] != ch["frequency_sign"]
            or ch["nyquist_zone"] not in (1, 2)
            or not np.isfinite(ch["rf_offset_hz"])
            or ch["rf_offset_hz"] < 0
            or not np.isfinite(ch["phase_offset_rad"])
        ):
            raise ValueError("Invalid channel mapping")
    return dict(mapping, phase_reference="dac_frame")


def model_details(root, name):
    """Return the same provenance, calibration and H-band details as the model inspector."""
    q = load_model(root, name)
    detail = dict(
        path=q["model_file"],
        sha256=q["model_sha256"],
        link_id=q["mapping"]["link_id"],
        reference_plane=q["mapping"]["reference_plane"],
        phase_reference=q["mapping"].get("phase_reference", "dac_frame"),
        channels=[],
        options={},
    )
    for m, binding in zip(q["models"], q["mapping"]["ch"]):
        meta = m["metadata"]
        response = np.abs(m["response"])
        row = {
            key: meta[key]
            for key in (
                "calibration_id",
                "evidence_kind",
                "dac_current_requested_ua",
                "input_amplitude",
                "pulse_width_us",
                "limitations",
            )
            if key in meta
        }
        row.update(
            valid_band_hz=list(meta["valid_band_hz"]),
            physical_port=binding["physical_port"],
            nyquist_zone=binding["nyquist_zone"],
            rf_offset_hz=binding["rf_offset_hz"],
            phase_sign=binding["phase_sign"],
            magnitude_range=[float(response.min()), float(response.max())],
        )
        detail["channels"].append(row)
    for key in (
        "delay_model_policy",
        "hold_cycles",
        "phase_trim_rad",
        "delay_phase_trim_s",
        "delay_anchor_hz",
    ):
        if key in q["options"]:
            val = q["options"][key]
            detail["options"][key] = (
                val.tolist() if isinstance(val, np.ndarray) else val
            )
    return detail


def link_model(freq_hz, response, meta):
    x = np.asarray(freq_hz)
    response = np.asarray(response)
    lo, hi = meta["valid_band_hz"]
    if (
        not np.issubdtype(x.dtype, np.number)
        or np.iscomplexobj(x)
        or x.ndim != 1
        or len(x) < 2
        or x.shape != response.shape
        or not np.all(np.isfinite(x))
        or not np.all(np.diff(x) > 0)
        or not np.all(np.isfinite(response))
        or not x[0] <= lo < hi <= x[-1]
        or not 0 < meta["min_magnitude"] <= np.min(abs(response))
        or meta["logical_channel"] not in (0, 1)
        or any(
            not isinstance(meta[k], str) or not meta[k].strip()
            for k in (
                "physical_port",
                "reference_plane",
                "frequency_mapping",
                "calibration_id",
            )
        )
    ):
        raise ValueError("Invalid measured H or calibration metadata")
    return dict(
        schema="WP8B-LINK-1",
        freq_hz=x.astype(float, copy=False),
        response=response.astype(complex, copy=False),
        metadata=meta,
    )


def evaluate(model, frequencies, policy=None):
    model = link_model(model["freq_hz"], model["response"], model["metadata"])
    meta = model["metadata"]
    x, response = model["freq_hz"], model["response"]
    lo, hi = meta["valid_band_hz"]
    if policy is None:
        policy = meta.get("boundary_policy", "strict")
    f = np.asarray(frequencies, dtype=float)
    if not f.size or not np.all(np.isfinite(f)):
        raise ValueError("Invalid H query")
    if policy == "hold":
        f = np.clip(f, lo, hi)
    elif policy != "strict" or np.min(f) < lo or np.max(f) > hi:
        raise ValueError("Frequency outside measured H band")
    return np.exp(
        np.interp(f, x, np.log(abs(response)))
        + 1j * np.interp(f, x, np.unwrap(np.angle(response)))
    )


def apply_gain(samples, amplitude, bypass=False):
    samples, amplitude = np.asarray(samples), np.asarray(amplitude)
    if (
        samples.dtype != np.int16
        or amplitude.dtype != np.uint16
        or amplitude.shape not in ((), samples.shape)
    ):
        raise ValueError(
            "Gain expects int16 samples and scalar or same-shaped uint16 amplitudes"
        )
    if type(bypass) is not bool:
        raise ValueError("bypass must be boolean")
    if bypass:
        return samples
    return ((samples.astype(np.int32) * amplitude.astype(np.int32)) >> 16).astype(
        np.int16
    )


def pack_image(channels, pri_max, transaction=1, enable=1):
    if len(channels) != 2:
        raise ValueError("Two correction descriptors required")
    h = bytearray(128)
    h[:8] = b"DPD1\x01\x00\x10\x01"
    struct.pack_into("<H", h, 8, 128)
    struct.pack_into("<I", h, 12, integer(transaction, 1, 2**32 - 1))
    struct.pack_into(
        "<IIHHI", h, 32, integer(pri_max, 0, 399999), integer(enable, 0, 1), 2, 4, 1
    )
    payload = bytearray()
    previous_end = 0
    for i, ch in enumerate(channels):
        start, length, f, k, hold = (
            integer(
                ch[name],
                int(name in ("length_words", "lut_hold_cycles")),
                200000 if name == "length_words" else 2**32 - 1,
            )
            for name in (
                "start_word",
                "length_words",
                "f_cw",
                "k_cw",
                "lut_hold_cycles",
            )
        )
        entries = np.atleast_1d(ch["lut_entries"])
        if (
            entries.ndim != 1
            or not np.issubdtype(entries.dtype, np.number)
            or not np.isrealobj(entries)
            or not np.all(np.isfinite(entries))
            or np.any(entries < 0)
            or np.any(entries > 2**32 - 1)
            or not np.all(entries == np.floor(entries))
        ):
            raise ValueError("Invalid u32 LUT entries")
        n = integer(len(entries), 1, 65536)
        if (
            ch.get("lut_length", n) != n
            or n * hold < length
            or start < previous_end
            or start + length > pri_max + 1
        ):
            raise ValueError("Invalid LUT length, coverage or channel interval")
        raw = entries.astype("<u4").tobytes()
        struct.pack_into(
            "<8I",
            h,
            48 + i * 32,
            start,
            length,
            f,
            k,
            hold,
            n,
            len(payload),
            crc32(raw),
        )
        previous_end = start + length
        payload += raw
    struct.pack_into("<II", h, 16, len(payload), crc32(payload))
    struct.pack_into("<I", h, 24, crc32(h))
    return bytes(h + payload)


def validate_config(config):
    """Validate a legacy correction descriptor prior to any integer narrowing."""
    integer(config["lut_format"], 1, 1)
    if any("lut_length" not in config[key] for key in ("ch0", "ch1")):
        raise ValueError("Each channel must declare lut_length")
    raw = pack_image(
        [config["ch0"], config["ch1"]],
        config["pri_max"],
        config["transaction_id"],
        config["dpd_enable"],
    )
    return unpack_image(raw)


def unpack_image(frame):
    """Decode a DPD_UPDATE image and verify both CRC levels and the descriptors."""
    if len(frame) < 128 or frame[:8] != b"DPD1\x01\x00\x10\x01":
        raise ValueError("Invalid correction image header")
    tx, length, stored_crc = struct.unpack_from("<3I", frame, 12)
    if len(frame) != 128 + length or crc32(frame[128:]) != stored_crc:
        raise ValueError("Incorrect correction payload length or CRC")
    pri, enable = struct.unpack_from("<2I", frame, 32)
    descriptors = []
    for i in range(2):
        start, words, f, k, hold, n, offset, crc = struct.unpack_from(
            "<8I", frame, 48 + i * 32
        )
        if n > 65536 or offset + n * 4 > length:
            raise ValueError("Invalid correction table bounds")
        payload = frame[128 + offset : 128 + offset + n * 4]
        if crc32(payload) != crc:
            raise ValueError("Incorrect channel CRC")
        descriptors.append(
            dict(
                start_word=start,
                length_words=words,
                f_cw=f,
                k_cw=k,
                lut_hold_cycles=hold,
                lut_length=n,
                lut_entries=np.frombuffer(payload, dtype="<u4").copy(),
            )
        )
    if pack_image(descriptors, pri, tx, enable) != frame:
        raise ValueError("Incorrect header CRC, flags, reserved or placement fields")
    return dict(
        transaction_id=tx,
        pri_max=pri,
        dpd_enable=enable,
        lut_format=1,
        ch0=descriptors[0],
        ch1=descriptors[1],
    )


def quantize_phase(rad):
    rad = np.asarray(rad)
    if not np.isrealobj(rad) or not np.all(np.isfinite(rad)):
        raise ValueError("Invalid phase")
    return (np.floor(np.mod(rad / TAU, 1) * 65536 + 0.5) % 65536).astype(np.uint16)


def quantize_amplitude(gain):
    gain = np.asarray(gain)
    if not np.isrealobj(gain) or not np.all((0 <= gain) & (gain <= 1)):
        raise ValueError("Amplitude outside [0,1]")
    return np.minimum(65535, np.floor(gain * 65536 + 0.5)).astype(np.uint16)


def compile_link_channel(
    samples, model, hold_cycles, profile, normalization=None, enforce=True
):
    """Compile one measured trajectory; enforce the caller's quality profile by default."""
    kind = samples["kind"]
    if kind not in ("LFM", "NLFM", "synthetic") or type(enforce) is not bool:
        raise ValueError("Invalid trajectory kind or enforcement policy")
    vectors = []
    for key in ("baseline_phase_rad", "target_phase_rad", "frequency_hz"):
        v = np.asarray(samples[key])
        if (
            v.ndim != 1
            or not np.issubdtype(v.dtype, np.floating)
            or not np.all(np.isfinite(v))
        ):
            raise ValueError("Trajectories must be finite real vectors")
        vectors.append(v)
    if len({v.size for v in vectors}) != 1:
        raise ValueError("Trajectory lengths differ")
    h = evaluate(model, vectors[-1])
    scale = np.min(abs(h)) if normalization is None else normalization
    return compile_channel(
        *vectors,
        model,
        h,
        hold_cycles,
        scale,
        profile,
        enforce,
        kind,
        normalization is not None,
    )


def _json_metadata(value):
    # jsonencode in the released MATLAB codec uses scientific notation for
    # double values >= 1e6 or < 1e-4. Typed integers retain their decimal form.
    if isinstance(value, np.generic):
        return _json_metadata(value.item())
    if isinstance(value, np.ndarray):
        return _json_metadata(value.tolist())
    if isinstance(value, (list, tuple)):
        return "[" + ",".join(_json_metadata(v) for v in value) + "]"
    if isinstance(value, dict):
        return (
            "{"
            + ",".join(
                json.dumps(k, ensure_ascii=False) + ":" + _json_metadata(v)
                for k, v in value.items()
            )
            + "}"
        )
    if isinstance(value, float):
        if not math.isfinite(value):
            return "null"
        if abs(value) >= 1e6 or 0 < abs(value) < 1e-4:
            m, e = np.format_float_scientific(value, unique=True, trim="-").split("e")
            if abs(value) >= 1e6 and "." not in m:
                m += ".0"
            return m + "E" + format(int(e), "+d")
        return np.format_float_positional(value, unique=True, trim="-")
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"))


def input_digest(samples, model, profile):
    digest = sha256()
    for label, values in zip(
        (
            "baseline_phase_rad",
            "target_phase_rad",
            "frequency_hz",
            "model_freq_hz",
            "H_real",
            "H_imag",
        ),
        (
            samples["baseline_phase_rad"],
            samples["target_phase_rad"],
            samples["frequency_hz"],
            model["freq_hz"],
            np.real(model["response"]),
            np.imag(model["response"]),
        ),
    ):
        v = np.asarray(values, dtype="<f8")
        digest.update(label.encode() + b"\0" + struct.pack("<Q", v.size))
        digest.update(v.tobytes())
    for obj in (model["metadata"], profile):
        digest.update(_json_metadata(dict(sorted(obj.items()))).encode() + b"\0")
    digest.update(samples["kind"].encode())
    return digest.hexdigest().upper()


def compile_channel(
    base,
    desired,
    frequencies,
    model,
    response,
    hold,
    scale,
    profile,
    enforce=False,
    kind="LFM",
    shared=True,
):
    n = len(base)
    if n % 16 or not 16 <= n <= 3200000 or not (0 < scale <= np.min(abs(response))):
        raise ValueError("Invalid sample trajectory or shared normalization")
    integer(hold, 1, n // 16)
    if ceil(n / (16 * hold)) > 65536:
        raise ValueError("LUT exceeds 65536 entries")
    phase = np.unwrap(np.angle(response))
    residual = desired - base - phase
    magnitude = scale / abs(response)
    first = np.arange(0, n, 16 * hold)
    centers = (first + np.minimum(first + 16 * hold - 1, n - 1)) * 0.5
    # Integer or half-integer center with the original interpolation ordering.
    left = centers.astype(int)
    right = np.ceil(centers).astype(int)

    def center(v):
        return v[left] + (centers - left) * (v[right] - v[left])

    phi = quantize_phase(center(residual))
    amp = quantize_amplitude(center(magnitude))
    entries = (amp.astype(np.uint32) << 16) | phi
    index = np.arange(n) // (16 * hold)
    wrapped = (
        np.mod(base + phi[index] * (TAU / 65536) + phase - desired + np.pi, TAU) - np.pi
    )
    gain = amp[index] / 65536 * abs(response) / scale
    frequency_error = np.diff(np.unwrap(wrapped)) * (FS / TAU)
    spectrum = abs(np.fft.fft(gain * np.exp(1j * wrapped)))
    with np.errstate(divide="ignore", invalid="ignore"):
        metrics = dict(
            amplitude_ripple_db=20 * np.log10(gain.max() / gain.min()),
            phase_rms_rad=np.sqrt(np.mean(wrapped**2)),
            frequency_rms_hz=np.sqrt(np.mean(frequency_error**2)),
            residual_sfdr_db=20 * np.log10(spectrum[0] / spectrum[1:].max()),
        )
    for key in (
        "max_amplitude_ripple_db",
        "max_phase_rms_rad",
        "max_frequency_rms_hz",
        "min_residual_sfdr_db",
    ):
        if not np.isfinite(profile[key]) or key.startswith("max") and profile[key] < 0:
            raise ValueError("Invalid threshold in quality profile")
    passed = all(
        np.isfinite(profile[limit])
        and (
            v >= profile[limit]
            if limit.startswith("min")
            else profile[limit] >= 0 and v <= profile[limit]
        )
        for (name, v), limit in zip(
            metrics.items(),
            (
                "max_amplitude_ripple_db",
                "max_phase_rms_rad",
                "max_frequency_rms_hz",
                "min_residual_sfdr_db",
            ),
        )
    )
    if enforce and not passed:
        raise ValueError(f"Quality thresholds exceeded: {metrics}")
    provenance = dict(profile, shared_normalization=scale) if shared else profile
    digest = input_digest(
        dict(
            baseline_phase_rad=base,
            target_phase_rad=desired,
            frequency_hz=frequencies,
            kind=kind,
        ),
        model,
        provenance,
    )
    return dict(
        enabled=True,
        kind=kind,
        schema="WP8B-COMPILED-1",
        lut_entries=entries,
        lut_length=len(entries),
        lut_hold_cycles=hold,
        normalization=scale,
        metrics=metrics,
        profile=profile,
        model_metadata=model["metadata"],
        quality_gate_enabled=enforce,
        reference_profile_met=bool(passed),
        input_sha256=digest,
        channel_words=n // 16,
        quantization="WP5-phase-u16-amp-Q0.16",
        sample_rate_hz=FS,
        samples_per_word=16,
        evidence_kind="offline-model-not-RF-acceptance",
    )


def reference(time_seconds, target):
    values = [
        target[k]
        for k in ("start_hz", "stop_hz", "duration_s", "origin_s", "phase0_rad")
    ]
    if (
        not np.all(np.isfinite(values))
        or min(values[:2]) < 0
        or values[2] <= 0
        or not isinstance(target["reference_plane"], str)
        or not target["reference_plane"].strip()
    ):
        raise ValueError("Invalid global LFM target")
    t = np.asarray(time_seconds, dtype=float) - target["origin_s"]
    if not np.all(np.isfinite(t)):
        raise ValueError("Invalid sample times")
    slope = (target["stop_hz"] - target["start_hz"]) / target["duration_s"]
    return target["start_hz"] + slope * t, target["phase0_rad"] + TAU * (
        target["start_hz"] * t + 0.5 * slope * t**2
    )


def compile_quality(cfg, quality, target, policy, amplitude_policy):
    if amplitude_policy not in ("raw_fullscale", "legacy"):
        raise ValueError("Unsupported amplitude policy")
    channels = cfg["ch"]
    opts, mapping = quality["options"], validate_mapping(quality["mapping"])
    starts = np.array([mround(ch["delay_us"] * 6400) for ch in channels])
    advances = np.array([ch["advance_ps"] * 1e-12 for ch in channels])
    coarse = np.array([mround(a * FS) for a in advances])
    residual = advances - coarse / FS
    shifted = starts - coarse
    common = max(0, -min(shifted))
    emitted = shifted + common
    delay_policy = opts.get("delay_model_policy", "extra_residual")
    if np.any(advances) and opts.get("delay_model_policy") not in (
        "extra_residual",
        "includes_requested_advance",
    ):
        raise ValueError("Nonzero advance requires a declared delay model policy")
    scale = np.inf
    first = 0
    descriptions, trajectories = [], []
    for i, ch in enumerate(channels):
        count = mround(ch["width_us"] * 6400)
        words = ceil(count / 16)
        if not 1 <= words <= 200000:
            raise ValueError("Quality window must fit 1..200000 words")
        fk = (
            (ch["stop_MHz"] - ch["start_MHz"])
            * 1e6
            / (count / FS)
            * 2**48
            / (2 * FS**2)
        )
        if not -(2**31) <= fk <= 2**31 - 1:
            raise ValueError("Signed K overflow")
        k = mround(fk)
        f = mround(ch["start_MHz"] * 1e6 / FS * 2**32) % 2**32
        descriptions.append(
            dict(start_word=first, length_words=words, f_cw=f, k_cw=k % 2**32)
        )
        first += words
        if not ch["enabled"]:
            trajectories.append(None)
            continue
        mapper = mapping["ch"][i]
        model = quality["models"][i]
        binding = dict(
            link_id=mapping["link_id"],
            sample_rate_hz=FS,
            word_rate_hz=4e8,
            reference_plane=mapping["reference_plane"],
            channel=mapper,
        )
        if (
            model["metadata"]["quality_binding"] != binding
            or mapper["nyquist_zone"] != cfg["dac"]["nyquist"][i]
        ):
            raise ValueError("Calibration/selected channel binding mismatch")
        local = np.arange(words * 16) / FS
        rf, phase_rf = reference(starts[i] / FS + local + residual[i], target)
        image = (rf - mapper["rf_offset_hz"]) / mapper["frequency_sign"]
        zone = mapper["nyquist_zone"]
        if min(image) < (zone - 1) * FS / 2 or max(image) > zone * FS / 2:
            raise ValueError("Requested trajectory leaves declared Nyquist image")
        query = rf.copy()
        query[count:] = rf[count - 1]
        measured = evaluate(model, query, policy)
        if amplitude_policy == "legacy":
            scale = min(scale, np.min(abs(measured)))
        original = model["response"]
        if delay_policy == "includes_requested_advance":
            original = original * np.exp(1j * TAU * model["freq_hz"] * advances[i])
        sign = mapper["phase_sign"]
        effective = dict(
            model,
            response=abs(original)
            / (ch["amplitude"] or 1)
            * np.exp(1j * sign * np.unwrap(np.angle(original))),
        )
        h = evaluate(effective, query, policy)
        scale = min(scale, np.min(abs(h)))
        baseline = TAU * (
            f * FS / 2**32 * local + 0.5 * (2 * k * FS**2 / 2**48) * local**2
        )
        phase_lo = (
            TAU * mapper["rf_offset_hz"] * (emitted[i] / FS + local)
            + mapper["phase_offset_rad"]
        )
        desired = (
            (phase_rf - phase_lo) / sign
            + ch["phase_deg"] * np.pi / 180
            + opts["phase_trim_rad"][i]
        )
        desired -= TAU * (rf - opts["delay_anchor_hz"]) * opts["delay_phase_trim_s"][i]
        desired += sign * ch["phase_trim_deg"] * np.pi / 180
        trajectories.append((baseline, desired, query, effective, h))
    results = []
    for i, traj in enumerate(trajectories):
        words = descriptions[i]["length_words"]
        if traj is None:
            qc = dict(
                enabled=False,
                lut_entries=np.array([0], dtype=np.uint32),
                lut_length=1,
                lut_hold_cycles=words,
            )
        else:
            hold = max(1, ceil(words / 65536))
            qc = compile_channel(*traj, hold, scale, opts["profile"])
            requested = int(opts["hold_cycles"][i])
            qc.update(
                requested_hold_cycles=requested,
                attempted_hold_cycles=hold,
                resolution_adapted=hold != requested,
            )
            if channels[i]["amplitude"] == 0:
                qc["lut_entries"] &= 65535
        descriptions[i].update(qc)
        results.append(qc)
    pri_max = sum(ceil(ch["width_us"] * 400) for ch in channels) - 1
    return pack_image(descriptions, pri_max), dict(
        schema="LFM-QUALITY-V108-3",
        channels=results,
        amplitude_smoothing=[None, None],
        phase_reference="dac_frame",
        phase_reference_origin="actual DAC frame t_emit=0",
        phase_trim_deg=[ch["phase_trim_deg"] for ch in channels],
        external_lo_epoch="NOT_BOUND",
        target_origin_semantics="origin_s shifts only the RF trajectory integral",
        shared_normalization=scale,
        mapping=mapping,
        target=target,
        amplitude_policy=amplitude_policy,
        options=opts,
        delay_model_policy=delay_policy,
        coarse_advance_samples=coarse,
        residual_advance_s=residual,
        common_origin_shift_samples=common,
        hardware_or_rf_acceptance=False,
    )
