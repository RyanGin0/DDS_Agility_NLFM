import unittest
import struct
from waveform_compiler import compact_plan as lab, protocol as wire, compiler as c
from waveform_compiler.quadratic_sweep import advance
from test_compact_compiler import lab_config

def fixture():
    cfg=lab_config();cfg['nlfm']['global_duration_us']=500
    cfg['dac']={'nyquist':[1,2]};cfg['pri_us']=1000
    for i,ch in enumerate(cfg['ch']):
        ch.update(start_MHz=i*3200,stop_MHz=(i+1)*3200,delay_us=0,
                  advance_ps=0,phase_deg=0,phase_trim_deg=0)
    return cfg

class GlobalTest(unittest.TestCase):
    def test_full_recurrence_and_wire(self):
        packet,r=lab.compile_compact_plan(fixture());decoded=wire.unpack(packet)
        states=[list(struct.unpack_from('<Q3q',s,12)) for s in decoded['segments']]
        state=states[0][:];split=r['split_sample'];count=r['global_sample_count']
        self.assertEqual(sum(x['sample_count'] for x in r['profiles']),3200000)
        self.assertEqual(r['profiles'][1]['start_sample'],r['profiles'][0]['sample_count'])
        for n in range(count):
            if n==split:self.assertEqual(state,states[1])
            if n in (0,split-1,split,count-1):self.assertEqual(state,advance(states[0],n))
            state=[(state[0]+state[1])%c.Q,state[1]+state[2],state[2]+state[3],state[3]]
        self.assertLess(lab.frequency_word(states[0],split-1),c.FS/2)
        self.assertGreaterEqual(lab.frequency_word(states[1],0),c.FS/2)
        print('GLOBAL500 split_samples=%d split_us=%s exact_state=%s'%(split,r['split_us'],r['digital_seam_state_exact']))
    def test_reject_unsupported(self):
        for key,value in [('global_duration_us',1000)]:
            cfg=fixture();cfg['nlfm'][key]=value
            with self.assertRaises(ValueError):lab.compile_compact_plan(cfg)
        cfg=fixture();cfg['ch'][1]['phase_deg']=1
        with self.assertRaises(ValueError):lab.compile_compact_plan(cfg)

if __name__=='__main__':unittest.main()
