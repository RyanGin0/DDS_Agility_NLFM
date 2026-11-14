"""Compile a waveform plan offline; no device access."""
import argparse,json,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'python'))
from waveform_compiler.compiler import compile_config
if __name__=='__main__':
 p=argparse.ArgumentParser();p.add_argument('config');p.add_argument('output');p.add_argument('--correction');a=p.parse_args()
 cfg=json.loads(Path(a.config).read_text(encoding='utf-8-sig'))
 packet,report=compile_config(cfg,Path(a.correction).read_bytes() if a.correction else None)
 Path(a.output).write_bytes(packet);Path(a.output+'.json').write_text(json.dumps(report,indent=2))
 print('WAVEFORM_PLAN_COMPILED profiles=%d segments=%d bytes=%d'%(report['profile_count'],report['segment_count'],len(packet)))
