"""Little-endian PLN1 schema 3 serialization, without schema 2 changes."""
import struct
import zlib

HEADER = 256
Q60 = 1 << 60
MAX_PAYLOAD = 586368
LAB_COMPACT = 0x10
GENERAL_NLFM = 0x20
GENERAL_NLFM_CAPACITY = 2048
LAB_ABI_VERSION = 0x00030003
LAB_CAPABILITY = 0x200


def crc(data):
    return zlib.crc32(data) & 0xffffffff


def segment(index, start, length, phase, amplitude):
    if not 0 <= phase[0] < Q60 or length < 1:
        raise ValueError('segment phase/length range')
    for value in (*phase[1:], *amplitude):
        if not -(1 << 63) <= value < (1 << 63):
            raise ValueError('signed64 coefficient overflow')
    body = struct.pack('<IIIQ7qII', index, start, length, phase[0],
                       *phase[1:], *amplitude, 0, 0)
    assert len(body) == 84
    return body + struct.pack('<I', crc(body))


def profile(pid, channel, kind, words, offset, count, first, f=0, k=0,
            lut_offset=0, lut_length=0, lut_hold=0):
    body = struct.pack('<6I5Q9I', pid, channel, kind, words, f, k,
                       first[0], *(v & ((1 << 64)-1) for v in first[1:]), 0,
                       0, 0, lut_offset, lut_length, lut_hold, offset, count, 65535, 0)
    assert len(body) == 100
    return body + struct.pack('<I', crc(body))


def channel_enables(channels):
    """Existing schema3 slot enables; omitted fields preserve old packet bytes.

    The selected PS accepts one disabled channel, but rejects a fully disabled
    pair. STOP is the supported way to silence both channels. Disabled channel
    descriptors remain present and valid so pairing/ownership stay unchanged.
    """
    if len(channels) != 2:
        raise ValueError('two channels per group')
    enabled = [ch.get('enabled', True) for ch in channels]
    if any(type(value) is not bool for value in enabled):
        raise ValueError('channel enabled must be logical true/false')
    if not any(enabled):
        raise ValueError('both channels disabled: selected firmware rejects an empty pair; use STOP')
    return enabled


def slot(index, duration, ids, starts, fine, tails, enabled=None):
    enabled = channel_enables([dict(enabled=v) for v in enabled]) if enabled is not None else [True, True]
    body = struct.pack('<15I', index, duration, int(enabled[0]), ids[0], starts[0],
                       int(enabled[1]), ids[1], starts[1], 1, 0xffffffff, 5,
                       fine[0], fine[1], tails[0], tails[1])
    return body + struct.pack('<I', crc(body))


def frame(profiles, slots, segments, cfg, lut=b''):
    tables = b''.join(profiles + slots + segments)
    payload = tables + lut
    if len(payload) > MAX_PAYLOAD:
        raise ValueError('schema3 payload capacity exceeded')
    head = bytearray(HEADER)
    struct.pack_into('<4s4BHHIIIII', head, 0, b'DPD1', 1, 1, 0x12, 1,
                     HEADER, 0, 1, len(payload), crc(payload), 0, 0)
    mode = {'LFM_QUALITY': 0, 'NLFM_DEMO': 1, 'AGILE': 2}[cfg['mode']]
    agile = cfg.get('agile', {}) if mode == 2 else {}
    active = agile.get('active_profile', 1)
    groups = agile.get('profiles', []) if mode == 2 else [{'id': 1}]
    if isinstance(groups,dict):groups=[groups]
    first_slot = next(i for i, group in enumerate(groups) if group['id'] == active) if mode == 2 else 0
    zones = cfg.get('dac', {}).get('nyquist', [1, 1])
    duration = struct.unpack_from('<I', slots[first_slot], 4)[0]
    if agile.get('switch_policy','FAST_ABORT')!='FAST_ABORT':
        raise ValueError('FAST_ABORT is the only supported switch policy')
    policy = 1
    dwell = round(float(agile.get('dwell_us', duration / 400)) * 400)
    if dwell < 1 or dwell > duration:
        raise ValueError('dwell must cover >=1 word inside selected slot')
    values = {32:0x504c4e31,36:3,40:cfg.get('plan_id',0x108),44:crc(tables),48:1,52:1,
              56:1,60:0,64:zones[0],68:zones[1],72:len(profiles),76:len(slots),80:len(segments),
              84:0,88:len(profiles)*104,92:len(profiles)*104+len(slots)*64,96:len(tables),
              100:len(lut),104:crc(lut) if lut else 0,108:first_slot,112:0,116:0,120:0,124:0,
              128:64,132:16,136:0,140:128 if cfg.get('lab',{}).get('enabled',False) else 512,144:1,148:2500,152:16,156:16,
              168:400000000,172:mode,176:int(cfg.get('compensation',False)),180:policy,
              184:struct.unpack_from('<I',slots[first_slot],12)[0],188:dwell,192:104,196:64,200:88,
              204:7 | (8 if cfg.get('stitch',{}).get('enabled',False) else 0) | (LAB_COMPACT if cfg.get('lab',{}).get('enabled',False) else 0)}
    for offset, value in values.items():
        struct.pack_into('<I',head,offset,value)
    struct.pack_into('<Q',head,160,6400000000)
    struct.pack_into('<I',head,24,crc(head))
    return bytes(head)+payload


def unpack(data):
    """Strict offline integrity decoder used by tests and vector generators."""
    if len(data)<HEADER or data[:8]!=b'DPD1\x01\x01\x12\x01':
        raise ValueError('schema3 transport')
    h=bytearray(data[:HEADER]); expected=struct.unpack_from('<I',h,24)[0];h[24:28]=bytes(4)
    payload=data[HEADER:]
    if (struct.unpack_from('<HH', h, 8) != (HEADER, 0) or
            struct.unpack_from('<I', h, 28)[0] != 0 or
            struct.unpack_from('<2I', h, 32) != (0x504c4e31, 3) or
            len(payload) > MAX_PAYLOAD):
        raise ValueError('schema3 header identity/size')
    if crc(h)!=expected or crc(payload)!=struct.unpack_from('<I',h,20)[0] or len(payload)!=struct.unpack_from('<I',h,16)[0]:
        raise ValueError('schema3 frame CRC/length')
    flags=struct.unpack_from('<I',h,204)[0]
    general = bool(flags & GENERAL_NLFM)
    mask_count = struct.unpack_from('<I', h, 208)[0] if general else 0
    if (struct.unpack_from('<3I',h,192)!=(104,64,88) or flags&7!=7 or flags&~63 or
            any(h[212 if general else 208:]) or mask_count>256):
        raise ValueError('schema3 reserved/entry sizes')
    pc,sc,gc=struct.unpack_from('<3I',h,72)
    if not 1<=pc<=8 or not 1<=sc<=4 or gc>4096:
        raise ValueError('schema3 counts')
    mode=struct.unpack_from('<I',h,172)[0]
    if general and (mode != 1 or not flags & LAB_COMPACT):
        raise ValueError('general NLFM mode/compact capability')
    capacity = GENERAL_NLFM_CAPACITY if general else 128
    if mode not in (0,1):
        raise ValueError('schema3 unsupported or retired waveform mode')
    if flags & LAB_COMPACT:
        if pc!=2*sc or sc!=1 or gc>2*capacity:
            raise ValueError('lab compact counts/mode')
        if mode and flags&8:raise ValueError('lab demo does not support coherent stitch')
    offsets=struct.unpack_from('<4I',h,84)
    if offsets!=(0,pc*104,pc*104+sc*64,pc*104+sc*64+gc*88):raise ValueError('schema3 offsets')
    table_end = offsets[3]
    lut_length, lut_crc = struct.unpack_from('<2I', h, 100)
    lut_end = table_end + lut_length
    if (lut_end + mask_count*8 != len(payload) or
            crc(payload[:table_end]) != struct.unpack_from('<I', h, 44)[0] or
            crc(payload[table_end:lut_end]) != lut_crc):
        raise ValueError('schema3 table/LUT CRC/length')
    groups=[]
    for offset,count,size in zip(offsets[:3],(pc,sc,gc),(104,64,88)):
        entries=[payload[offset+i*size:offset+(i+1)*size] for i in range(count)]
        for entry in entries:
            if len(entry)!=size or crc(entry[:-4])!=struct.unpack_from('<I',entry,size-4)[0]:raise ValueError('entry CRC')
        groups.append(entries)
    # Match the selected schema3 PS validator: en=0 is a real inactive channel,
    # not a zero-amplitude waveform; all-off slots are rejected before transport.
    for entry in groups[1]:
        enabled = [struct.unpack_from('<I', entry, off)[0] for off in (8, 20)]
        if any(value not in (0, 1) for value in enabled) or not any(enabled):
            raise ValueError('schema3 slot channel enable requires 0/1 and at least one enabled channel; use STOP for both off')
    if flags & LAB_COMPACT:
        if struct.unpack_from('<I',h,140)[0]!=capacity:
            raise ValueError('lab compact capacity')
        for i,p in enumerate(groups[0]):
            channel,kind,words=struct.unpack_from('<3I',p,4)
            offset,count=struct.unpack_from('<2I',p,84)
            if channel!=i%2 or not 1<=words<=200000 or not 1<=count<=capacity or offset+count>gc:
                raise ValueError('lab compact profile capacity')
            if kind>2:raise ValueError('lab supports only CW/LFM/quadratic NLFM')
            if mode==0 and kind>1:raise ValueError('lab QUALITY requires CW/LFM')
            for s in groups[2][offset:offset+count]:
                if mode and any(struct.unpack_from('<3q',s,52)):
                    raise ValueError('lab demo requires static amplitude')
                if mode and s[44:52]!=groups[2][offset][44:52]:
                    raise ValueError('lab demo requires one fixed amplitude per profile')
            # Import locally to avoid the serializer/compiler import cycle.
            from .compact_plan import preparation_schedule
            preparation_schedule([dict(start_word=struct.unpack_from('<I',s,4)[0])
                                  for s in groups[2][offset:offset+count]], 17 if general else 33)
    result = dict(profiles=groups[0],slots=groups[1],segments=groups[2],lut=payload[table_end:lut_end])
    if general:
        schedule=list(struct.iter_unpack('<II',payload[lut_end:])); slot=groups[1][0]
        enables=[struct.unpack_from('<I',slot,i)[0] for i in (8,20)]
        if bool(schedule) != all(enables):
            raise ValueError('general NLFM schedule requires both channels')
        previous=-1; words=struct.unpack_from('<I',groups[0][0],12)[0]
        for word, mask in schedule:
            if not previous < word < words or mask > 65535:
                raise ValueError('general NLFM schedule geometry')
            previous=word
        result['rf_masks']=schedule
    return result
