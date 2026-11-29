#!/usr/bin/env python3
import argparse,hashlib,json,os,struct,subprocess,zlib
from pathlib import Path
parser=argparse.ArgumentParser(description='Native processor regression; no hardware access')
parser.add_argument('output',type=Path)
parser.add_argument('--cc',default=os.environ.get('CC','gcc'),help='C compiler executable')
parser.add_argument('--vectors',type=Path,help='Host-generated schema3/CWQ2 manifests and frames')
parser.add_argument('--nlfm-frame',type=Path,help='MATLAB test_general_nlfm pressure.bin')
args=parser.parse_args()
r=Path(__file__).resolve().parents[1];o=args.output.resolve();o.mkdir(parents=True,exist_ok=False)
env=os.environ.copy()
if Path(args.cc).is_file():
 args.cc=str(Path(args.cc).resolve());env['PATH']=str(Path(args.cc).parent)+os.pathsep+env.get('PATH','')
base=['processor/src/'+x+'.c' for x in ['waveform_protocol','waveform_runtime','waveform_hw_access','boot_epoch','correction_transaction','correction_controller']]
results=[]
def compile_test(name):
 sources=[base[0]] if name=='hop_protocol' else base+(['processor/src/waveform_tcp_server.c'] if 'tcp' in name or name=='host_frames' else [])
 exe=o/(name+('.exe' if os.name=='nt' else ''))
 cmd=[args.cc,'-std=c11','-Wall','-Wextra','-Werror','-Wno-misleading-indentation','-O2','-I','processor/src','-I','tests/native/mock',*sources,'tests/native/test_'+name+'.c','-o',str(exe)]
 with (o/(name+'_compile.log')).open('w',encoding='utf-8') as f:subprocess.run(cmd,cwd=r,env=env,stdout=f,stderr=subprocess.STDOUT,check=True)
 return exe
def run(name,exe,*parameters):
 result=subprocess.run([str(exe),*map(str,parameters)],cwd=r,env=env,capture_output=True,text=True,timeout=120)
 (o/(name+'.log')).write_text(result.stdout+result.stderr,encoding='utf-8')
 print(result.stdout+result.stderr,flush=True);result.check_returncode();results.append(name)
for name in ['hop_protocol','hop_mailbox','hop_tcp','waveform_tcp','boot_epoch']:
 run(name,compile_test(name))
# Independent legacy UPDATE/HELLO wire fixtures for the full stream stress suite.
def legacy_frame(entries):
 payload=struct.pack('<I',65535)*(entries*2);h=bytearray(128)
 struct.pack_into('<IBBBBHHIIIII',h,0,0x31445044,1,0,0x10,1,128,0,1,len(payload),zlib.crc32(payload),0,0)
 words=200000 if entries==65536 else 1;hold=4 if entries==65536 else 1
 struct.pack_into('<IIHHI',h,32,words*2-1,1,2,4,1)
 for channel in range(2):
  lut=payload[channel*entries*4:(channel+1)*entries*4]
  struct.pack_into('<8I',h,48+channel*32,channel*words,words,0x04000000,0,hold,entries,channel*entries*4,zlib.crc32(lut))
 struct.pack_into('<I',h,24,zlib.crc32(h));return h+payload
for label,entries in [('small',1),('max',65536)]:
 (o/('dpd_update_'+label+'.bin')).write_bytes(legacy_frame(entries))
hello=bytearray(struct.pack('<IBBBBHHIIIII',0x31445044,1,0,1,1,32,0,1,0,0,0,0))
struct.pack_into('<I',hello,24,zlib.crc32(hello));(o/'hello_request.bin').write_bytes(hello)
run('tcp_stream',compile_test('tcp_stream'),o)
exe=compile_test('tcp_lifecycle')
for case in ['receive','sent_pending','sent_flush','poll']:
 run('tcp_lifecycle_'+case,exe,case)
if args.vectors:
 directory=args.vectors.resolve();exe=compile_test('host_frames')
 manifests=[json.loads((directory/'schema3_manifest.json').read_text()),json.loads((directory/'cwq2_manifest.json').read_text())['frames']]
 for entries in manifests:
  for entry in entries:
   path=directory/entry['file']
   if hashlib.sha256(path.read_bytes()).hexdigest()!=entry['sha256'].lower():raise ValueError('Vector hash mismatch: '+str(path))
   run(path.stem,exe,path,entry.get('expected','ACCEPT'))
if args.nlfm_frame:
 run('general_nlfm_frame',compile_test('general_nlfm_frame'),args.nlfm_frame.resolve())
(o/'verification.json').write_text(json.dumps({'status':'PASS','suites':results,'compiler':args.cc,'hardware':'NOT_RUN'},indent=2),encoding='utf-8')

