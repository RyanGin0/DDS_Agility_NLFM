#!/usr/bin/env python3
"""Vendor simulation of CWQ2 with an independent Python random oracle."""
import argparse,json,subprocess
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
VIVADO=Path('/opt/AMDDesignTools/2025.2/Vivado/bin')
def main():
 p=argparse.ArgumentParser();p.add_argument('output',type=Path);a=p.parse_args();o=a.output.resolve();o.mkdir(parents=True,exist_ok=False)
 hist={}
 with (o/'random_expected.mem').open('w') as f:
  for n,count,state in [(2,10000,1),(3,150000,1),(5,150000,1),(127,150000,1),(129,150000,1),(255,150000,1),(256,240000,1),(3,1000,123),(129,1000,0xffffffff)]:
   initial_seed=state;last=None;h=[0]*n
   for _ in range(count):
    limit=n-(last is not None);mask=(1<<(limit-1).bit_length())-1
    for attempt in range(1024):
     state^=(state<<13)&0xffffffff;state^=state>>17;state^=(state<<5)&0xffffffff
     index=(state>>24)&mask
     if index<limit:break
    else:raise AssertionError('random watchdog')
    if last is not None and index>=last:index+=1
    assert index!=last
    last=index;h[index]+=1;f.write(f'{state:08x}{index:02x}\n')
   hist[f"{n}:{initial_seed}"]=h
 (o/'random_histograms.json').write_text(json.dumps(hist))
 for tool,args in [('xvlog',['--sv',str(ROOT/'fpga/rtl/cw_hop_controller.sv'),str(ROOT/'tests/rtl/tb_hop_random.sv')]),('xelab',['work.tb_hop_random','-s','cw256','-mt','off']),('xsim',['cw256','--runall'])]:
  with (o/(tool+'.log')).open('w') as log:subprocess.run([str(VIVADO/tool),*args],cwd=o,stdout=log,stderr=subprocess.STDOUT,check=True,timeout=3600)
  print(tool,'PASS',flush=True)
 log=(o/'xsim.log').read_text();assert 'CW256_PASS' in log and 'Fatal:' not in log,log[-2500:]
 print(log[-2000:]);(o/'verification.json').write_text(json.dumps({'status':'PASS','random_hops':1002000,'capacities':[2,3,5,127,129,255,256]},indent=2))
if __name__=='__main__':main()
