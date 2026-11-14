"""Compile a waveform plan offline; no device access."""
import argparse,json,sys
from pathlib import Path
if __name__=='__main__':
 p=argparse.ArgumentParser();p.add_argument('config');p.add_argument('output');p.add_argument('--correction');p.add_argument('--python-source');a=p.parse_args()
 if a.python_source:
  modules=Path(a.python_source)
 else:
  manifest=next((folder/'paths.json' for folder in Path(__file__).resolve().parents if (folder/'paths.json').is_file()),None)
  if manifest is None:p.error('Cannot locate paths.json; provide --python-source.')
  modules=manifest.parent/json.loads(manifest.read_text(encoding='utf-8-sig'))['paths']['python_modules_dir']
 sys.path.insert(0,str(modules))
 from waveform_compiler.compiler import compile_config
 cfg=json.loads(Path(a.config).read_text(encoding='utf-8-sig'))
 packet,report=compile_config(cfg,Path(a.correction).read_bytes() if a.correction else None)
 Path(a.output).write_bytes(packet);Path(a.output+'.json').write_text(json.dumps(report,indent=2))
 print('WAVEFORM_PLAN_COMPILED profiles=%d segments=%d bytes=%d'%(report['profile_count'],report['segment_count'],len(packet)))
