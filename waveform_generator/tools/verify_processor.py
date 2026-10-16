#!/usr/bin/env python3
import json,subprocess,sys
from pathlib import Path
r=Path(__file__).resolve().parents[1];o=Path(sys.argv[1]);o.mkdir(parents=True,exist_ok=False)
base=['processor/src/'+x+'.c' for x in ['waveform_protocol','waveform_runtime','waveform_hw_access','boot_epoch','correction_transaction','correction_controller']]
results=[]
for name in ['hop_protocol','hop_mailbox','hop_tcp','waveform_tcp']:
 sources=['processor/src/waveform_protocol.c'] if name=='hop_protocol' else base+(['processor/src/waveform_tcp_server.c'] if 'tcp' in name else [])
 exe=o/name;cmd=['gcc','-std=c11','-Wall','-Wextra','-Werror','-Wno-misleading-indentation','-O2','-I','processor/src','-I','tests/native/mock',*sources,'tests/native/test_'+name+'.c','-o',str(exe)]
 with (o/(name+'_compile.log')).open('w') as f:subprocess.run(cmd,cwd=r,stdout=f,stderr=subprocess.STDOUT,check=True)
 result=subprocess.run([str(exe)],cwd=r,capture_output=True,text=True);(o/(name+'.log')).write_text(result.stdout+result.stderr);print(result.stdout+result.stderr,flush=True);result.check_returncode();results.append(name)
(o/'verification.json').write_text(json.dumps({'status':'PASS','suites':results},indent=2))
