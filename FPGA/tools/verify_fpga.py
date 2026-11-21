"""Run offline RF envelope, phase-generator and full hop integration simulations."""
import argparse,json,re,subprocess,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
VIVADO=Path('/opt/AMDDesignTools/2025.2/Vivado')
sys.path.insert(0,str(ROOT/'tools'))
from prepare_envelope_fixtures import prepare
p=argparse.ArgumentParser();p.add_argument('output',type=Path);p.add_argument('--dds-wrapper',required=True,type=Path);p.add_argument('--reference',type=Path);a=p.parse_args()
out=a.output.resolve();out.mkdir(parents=True,exist_ok=False)
def run(tool,*args):
 log=out/(tool+'_'+str(args[0]).replace('/','_')+'.log')
 with log.open('w') as f:subprocess.run([str(VIVADO/'bin'/tool),*map(str,args)],cwd=out,stdout=f,stderr=subprocess.STDOUT,check=True,timeout=1500)
 print(tool,'PASS',flush=True);return log
prepare(out/'fixtures')
for f in (out/'fixtures').glob('*.mem'):(out/f.name).write_bytes(f.read_bytes())
wrapper=a.dds_wrapper.resolve();run('xvhdl','--work','work',wrapper)
run('xvlog','--sv','--work','xpm',VIVADO/'data/ip/xpm/xpm_cdc/hdl/xpm_cdc.sv',VIVADO/'data/ip/xpm/xpm_memory/hdl/xpm_memory.sv')
sources=sorted((ROOT/'fpga/rtl').glob('*.sv'))+sorted((ROOT/'tests/rtl').glob('*.sv'))
checks=[('tb_rf_envelope','RF_ENVELOPE_PASS cases=6'),('tb_parallel_phase','V108_COMPACT_PHASE_PASS'),('tb_frequency_hopping','CW_INTEGRATED_PASS')]
if a.reference:
 sources+=sorted(a.reference.resolve().glob('gold_*.sv'))+[a.reference.resolve()/'tb_rf_equivalence.sv'];checks.append(('tb_rf_equivalence','TIMING_CHANGE_SAMPLED_OUTPUT_MATCH checks='))
run('xvlog','--sv','--work','work',*sources,VIVADO/'data/verilog/src/glbl.v')
lib=re.search(r'LIBRARY (dds_compiler_v\w+);',wrapper.read_text()).group(1)
records=[]
for top,marker in checks:
 run('xelab','work.'+top,'work.glbl','-L',lib,'-L','xpm','-L','unisims_ver','-s',top,'-debug','typical','-mt','off')
 log=run('xsim',top,'--runall');s=log.read_text();assert marker in s and not re.search(r'Fatal:|Error:|\$fatal',s),str(log)
 lines=[l for l in s.splitlines() if '_PASS' in l or '_MATCH' in l];records.append({'test':top,'log':str(log),'results':lines});print('\n'.join(lines),flush=True)
(out/'verification.json').write_text(json.dumps({'status':'PASS','records':records,'scope':'Behavioral simulation; RF samples and envelopes are digital checks, no hardware or analog measurements.'},indent=2)+'\n')
