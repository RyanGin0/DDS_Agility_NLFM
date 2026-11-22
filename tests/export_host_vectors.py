"""Export schema3 frames and their manifest for the native processor regressions."""
import hashlib
import json
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
from test_host_protocol import config, compile_config, wire, change_header

root = Path(__file__).resolve().parents[1]
output = root / 'audit/vectors'
output.mkdir(parents=True, exist_ok=True)
manifest = []
for kind in ('CW', 'LFM', 'NLFM'):
    cfg = config(kind)
    packet, report = compile_config(cfg)
    wire.unpack(packet)
    name = 'host_' + kind.lower() + '_schema3.bin'
    (output/name).write_bytes(packet)
    manifest.append(dict(file=name, bytes=len(packet), sha256=hashlib.sha256(packet).hexdigest(),
                         parameters=cfg, required_abi='0x00030003', expected='ACCEPT'))
    for offset, value in ((8,32),(28,1),(32,0),(36,2),(44,0),(100,4),(104,1)):
        bad = change_header(packet, offset, value)
        filename = f'host_{kind.lower()}_invalid_offset_{offset}.bin'
        (output/filename).write_bytes(bad)
        manifest.append(dict(file=filename, bytes=len(bad), sha256=hashlib.sha256(bad).hexdigest(),
                             mutated_offset=offset, value=value, outer_crc_recomputed=True, expected='REJECT'))
(output/'schema3_manifest.json').write_text(json.dumps(manifest, indent=2), encoding='utf-8')
print(f'Exported {len(manifest)} schema3 vectors; no network access.')
