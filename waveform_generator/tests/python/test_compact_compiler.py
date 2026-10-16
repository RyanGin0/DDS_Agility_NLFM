"""Independent, bounded software acceptance for ABI00030003 lab packets."""
import copy
import os
from decimal import Decimal, localcontext
import hashlib
import json
from pathlib import Path
import struct
import sys
import unittest

ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/"python"))
from waveform_compiler import compiler as c, protocol as wire, compact_plan as lab
from plan_config import config

D=Decimal


def lab_config(kind='NLFM',shape='quadratic',width=500):
    cfg=config(kind,shape,width);cfg['lab']=dict(enabled=True)
    return cfg


def reference_frequency(ch,n):
    """Analytic frequency at the physical midpoint of two DAC samples."""
    t=(D(n)+D('.5'))/c.FS
    advance=D(str(ch.get('advance_ps',0)));coarse=c.rounded(advance/c.TS_PS)
    t+=(advance-coarse*c.TS_PS)*D('1e-12')
    duration=D(str(ch['width_us']))*D('1e-6')
    f0=D(str(ch['start_MHz']))*1000000;f1=D(str(ch['stop_MHz']))*1000000
    if ch['kind']=='CW':return f0
    if ch['kind']=='LFM':return f0+(f1-f0)*t/duration
    assert ch['shape']=='quadratic'
    return f0+(f1-f0)*(t/duration)**2


def quality_fixture():
    """Reuse actual native-MATLAB LUT bytes; reconstruct only its bound header.

    This is compiler/packet compatibility evidence, not a new H-calibration or
    native MATLAB result. The original binary and its SHA remain untouched.
    """
    source=Path(os.environ.get('DDS_QUALITY_TEST_FIXTURE', str(ROOT/'tests/fixtures/synthetic_lfm_correction.bin')))
    if not source.is_file():
        raise FileNotFoundError('Generate the synthetic LFM correction fixture, then set DDS_QUALITY_TEST_FIXTURE to quality500_apply.bin')
    packet=source.read_bytes()
    # Offline decoder accepts compile images (VALIDATE), while this preserved
    # native fixture has LOAD_APPLY and its actual transport identities.
    compile_image=bytearray(packet);compile_image[6]=0x12;compile_image[24:28]=bytes(4)
    struct.pack_into('<I',compile_image,24,wire.crc(compile_image[:256]))
    decoded=wire.unpack(compile_image)
    cfg=lab_config('LFM','',500);cfg.update(mode='LFM_QUALITY',compensation=True)
    cfg['dac']['nyquist']=[1,1]
    header=bytearray(128);header[:4]=b'DPD1'
    for i,(ch,p) in enumerate(zip(cfg['ch'],decoded['profiles'])):
        ch.update(start_MHz=100+800*i,stop_MHz=900+800*i,amplitude=1,phase_deg=90 if i==0 else 0)
        words,f,k=struct.unpack_from('<3I',p,12)
        offset,length,hold=struct.unpack_from('<3I',p,72)
        struct.pack_into('<8I',header,48+i*32,i,words,f,k,hold,length,offset,wire.crc(decoded['lut'][offset:offset+length*4]))
    return cfg,bytes(header)+decoded['lut'],packet


class LabCompilerTests(unittest.TestCase):
    def test_full500_directions_zones_and_frequency_bound(self):
        with localcontext() as ctx:
            ctx.prec=80
            for shape in ('quadratic',):
                for reverse in (False,True):
                    cfg=lab_config(shape=shape)
                    endpoints=[(0,3200),(3200,6400)]
                    for ch,(lo,hi) in zip(cfg['ch'],endpoints):
                        ch.update(start_MHz=str(hi if reverse else lo),stop_MHz=str(lo if reverse else hi))
                    packet,report=c.compile_config(cfg);parsed=wire.unpack(packet)
                    self.assertEqual(struct.unpack_from('<I',packet,204)[0],23)
                    self.assertEqual(report['required_abi_version'],0x30003)
                    self.assertEqual([r['words'] for r in report['profiles']],[200000]*2)
                    for ch,row in zip(cfg['ch'],report['profiles']):
                        self.assertLessEqual(row['segment_count'],128)
                        self.assertEqual(row['segment_count'],1)
                        worst=D(0)
                        for seg in row['segments']:
                            count=min(seg['length_words']*16,row['sample_count']-seg['start_word']*16)
                            for n in {0,1,count//4,count//2,3*count//4,count-2}:
                                actual=lab.frequency_word(seg['phase'],n)
                                truth=reference_frequency(ch,seg['start_word']*16+n)
                                worst=max(worst,abs(actual-truth))
                        # Cubic phase's forward difference averages a quadratic
                        # frequency; midpoint differs by (f1-f0)/(12N^2).
                        midpoint=D(str(abs(float(ch['stop_MHz'])-float(ch['start_MHz']))))*1000000/(12*row['sample_count']**2)
                        self.assertLessEqual(worst,D(str(row['frequency_fit_error_bound_hz']))+midpoint+D('1e-6'))
                    self.assertFalse(parsed['lut'])

    def test_cubic_phase_analytic_integral_and_fractional_delay(self):
        with localcontext() as ctx:
            ctx.prec=80
            cfg=lab_config()
            cfg['ch'][0]['advance_ps']=5;cfg['ch'][1]['advance_ps']=-5
            _,report=c.compile_config(cfg)
            for ch,row in zip(cfg['ch'],report['profiles']):
                self.assertEqual(row['segment_count'],1)
                phase=row['segments'][0]['phase'];self.assertNotEqual(phase[3],0)
                T=D(str(ch['width_us']))*D('1e-6');r=D(str(ch['advance_ps']))*D('1e-12')
                f0=D(str(ch['start_MHz']))*1000000;df=D(str(ch['stop_MHz']-ch['start_MHz']))*1000000
                for n in (0,1,1599999,3199999):
                    t=D(n)/c.FS+r
                    truth=D(str(ch['phase_deg']))/360+f0*t+df*t**3/(3*T*T)
                    actual=D(c.polynomial(phase,n))/c.Q
                    err=abs((actual-truth+D('.5'))%1-D('.5'))
                    err=min(err,abs(err-1))
                    bound=(D('.5')*(1+n+n*(n-1)//2)+D(n*(n-1)*(n-2)//6))/c.Q
                    self.assertLessEqual(err,bound+D('1e-50'))

    def test_waveform_group_mode_removed(self):
        cfg=lab_config(width=50)
        cfg['mode']='AGILE'
        cfg['agile']=dict(profiles=[dict(id=1,ch=cfg['ch'])],active_profile=1)
        for enabled in (True,False):
            cfg['lab']['enabled']=enabled
            with self.assertRaises(ValueError):c.compile_config(cfg)

    def test_quality500_existing_lut_and_fk_unchanged(self):
        cfg,correction,original=quality_fixture()
        historical=copy.deepcopy(cfg);historical['lab']['enabled']=False
        old,oldreport=c.compile_config(historical,correction)
        new,newreport=c.compile_config(cfg,correction)
        self.assertEqual(new[256:],old[256:])
        self.assertEqual(wire.unpack(new)['lut'],correction[128:])
        self.assertEqual(newreport['profile_count'],2)
        self.assertTrue(all(r['segment_count']<=128 for r in newreport['profiles']))
        self.assertEqual(newreport['profiles'][0]['segments'],oldreport['profiles'][0]['segments'])
        self.assertEqual(newreport['profiles'][1]['segments'],oldreport['profiles'][1]['segments'])

    def test_quality_stitch_weights_preserved_and_schedule(self):
        cfg=lab_config('LFM','',500);cfg.update(mode='LFM_QUALITY',compensation=False)
        cfg['dac']['nyquist']=[1,1];cfg['ch'][1].update(start_MHz=400,stop_MHz=900,delay_us=400)
        m=dict(rf_offset_hz=0,frequency_sign=1,phase_sign=1,phase_offset_rad=0)
        cfg['stitch']=dict(enabled=True,mapping=dict(reference_plane='synthetic',link_id='test',ch=[m,m]),
            target=dict(kind='LFM',start_hz=100e6,stop_hz=900e6,duration_s=.0009,origin_s=0,phase0_rad=0,reference_plane='synthetic'))
        old=copy.deepcopy(cfg);old['lab']['enabled']=False
        historical,_=c.compile_config(old);new,report=c.compile_config(cfg)
        self.assertEqual(historical[256:],new[256:])
        self.assertTrue(any(any(s['amplitude'][1:]) for r in report['profiles'] for s in r['segments']))
        self.assertEqual(struct.unpack_from('<I',new,204)[0],31)
        self.assertTrue(all(r['segment_count']<=128 for r in report['profiles']))

    def test_schedule_late_one_word_guard_and_strict_deadline(self):
        good=[dict(start_word=s) for s in (0,80,160,240,241,500,600)]
        jobs=lab.preparation_schedule(good)
        self.assertTrue(all(j['slack_words']>0 for j in jobs))
        with self.assertRaisesRegex(ValueError,'prefetch'):
            lab.preparation_schedule([dict(start_word=s) for s in (0,10,20,33)])
        with self.assertRaisesRegex(ValueError,'prefetch'):
            lab.preparation_schedule([dict(start_word=s) for s in (0,1,2,3,4)])

    def test_declared_dac_frame_reference_preserves_packets(self):
        for enabled in (True,False):
            cfg=lab_config('CW','',20);cfg['lab']['enabled']=enabled
            cfg['mapping']=dict(ch=[dict(rf_offset_hz=18e9,phase_sign=-1)]*2)
            original,_=c.compile_config(cfg)
            cfg['mapping']['phase_reference']='dac_frame'
            explicit,report=c.compile_config(cfg)
            self.assertEqual(original,explicit)
            self.assertEqual(report['phase_reference'],'dac_frame')
            self.assertEqual(report['external_lo_epoch'],'NOT_BOUND')
            for ref in ('engine','trigger','absolute','',None,0):
                cfg['mapping']['phase_reference']=ref
                with self.assertRaisesRegex(ValueError,'phase_reference'):c.compile_config(cfg)
        # A nonzero RF integral origin never becomes the LO phase origin.
        cfg=lab_config('LFM','',500);cfg.update(mode='LFM_QUALITY',compensation=False)
        cfg['dac']['nyquist']=[1,1];cfg['ch'][1].update(start_MHz=400,stop_MHz=900,delay_us=400)
        m=dict(rf_offset_hz=0,frequency_sign=1,phase_sign=1,phase_offset_rad=.2)
        cfg['stitch']=dict(enabled=True,mapping=dict(reference_plane='synthetic',link_id='test',ch=[m,m]),
            target=dict(kind='LFM',start_hz=100e6,stop_hz=900e6,duration_s=.0009,origin_s=1e-12,phase0_rad=.1,reference_plane='synthetic'))
        original,_=c.compile_config(cfg);cfg['stitch']['mapping']['phase_reference']='dac_frame'
        self.assertEqual(original,c.compile_config(cfg)[0])
        cfg['stitch']['mapping']['phase_reference']='engine'
        with self.assertRaisesRegex(ValueError,'phase_reference'):c.compile_config(cfg)

    def test_exact_sample_advance_and_signed_rf_trim(self):
        cfg=lab_config('CW','',20);cfg['ch'][0]['advance_ps']=156.25
        cfg['ch'][1]['advance_ps']=5
        cfg['mapping']=dict(ch=[dict(rf_offset_hz=8e9,phase_sign=1),dict(rf_offset_hz=19e9,phase_sign=-1)])
        original,base=c.compile_config(cfg)
        cfg['ch'][0]['phase_trim_deg']=23;cfg['ch'][1]['phase_trim_deg']=-37
        _,trimmed=c.compile_config(cfg)
        self.assertEqual([r['start_sample'] for r in trimmed['profiles']],[0,3200001])
        self.assertEqual(trimmed['profiles'][0]['common_origin_shift_samples'],1)
        for before,after,expected in zip(base['profiles'],trimmed['profiles'],(23,37)):
            delta=(after['segments'][0]['phase'][0]-before['segments'][0]['phase'][0])%c.Q
            self.assertAlmostEqual(delta/c.Q*360,expected,places=12)
        self.assertEqual(wire.unpack(original)['slots'][0][44:52],struct.pack('<2I',0,1))

    def test_rejects_unsupported_lab_scope(self):
        base=lab_config()
        negatives=[]
        cfg=copy.deepcopy(base);cfg['ch'][0]['width_us']=500.1;negatives.append(cfg)
        cfg=copy.deepcopy(base);cfg['ch'][0]['amplitude_d1']=1;negatives.append(cfg)
        cfg=copy.deepcopy(base);cfg['stitch']=dict(enabled=True);negatives.append(cfg)
        cfg=copy.deepcopy(base);cfg['lab']['max_frequency_error_fraction']=0;negatives.append(cfg)
        cfg=copy.deepcopy(base);cfg['lab']['max_frequency_error_fraction']='1e-12';negatives.append(cfg)
        cfg=copy.deepcopy(base);cfg['schema']=2;negatives.append(cfg)
        cfg=copy.deepcopy(base);cfg['compensation']=True;negatives.append(cfg)
        cfg=copy.deepcopy(base);cfg['mode']='LFM_QUALITY';cfg['compensation']=False;negatives.append(cfg)
        for cfg in negatives:
            with self.assertRaises(ValueError):c.compile_config(cfg)
        cfg=copy.deepcopy(base);cfg['mode']='AGILE';cfg['pri_us']=100
        ch=lab_config(width=50)['ch'];ch[1]['delay_us']=50
        cfg['agile']=dict(profiles=[dict(id=i,ch=copy.deepcopy(ch)) for i in range(1,5)],active_profile=1,switch_policy='FAST_ABORT')
        with self.assertRaises(ValueError):c.compile_config(cfg)
        cfg['agile']['profiles'].pop();cfg['agile']['profiles'][0]['ch'][0]['width_us']=50.1
        with self.assertRaises(ValueError):c.compile_config(cfg)
        cfg['agile']['profiles'][0]['ch'][0]['width_us']=50;cfg['agile']['switch_policy']='FINISH_CURRENT_PULSE'
        with self.assertRaises(ValueError):c.compile_config(cfg)

    def test_removed_curve_rejected_in_all_current_compiler_entries(self):
        cfg=lab_config(shape='exponential')
        for enabled in (True,False):
            cfg['lab']['enabled']=enabled
            with self.assertRaisesRegex(ValueError,'quadratic'):c.compile_config(cfg)
        packet,_=c.compile_config(lab_config())
        bad=bytearray(packet);struct.pack_into('<I',bad,256+8,3)
        struct.pack_into('<I',bad,256+100,wire.crc(bad[256:356]))
        struct.pack_into('<I',bad,20,wire.crc(bad[256:]));bad[24:28]=bytes(4)
        struct.pack_into('<I',bad,24,wire.crc(bad[:256]))
        with self.assertRaisesRegex(ValueError,'quadratic'):wire.unpack(bad)


if __name__=='__main__':unittest.main()
