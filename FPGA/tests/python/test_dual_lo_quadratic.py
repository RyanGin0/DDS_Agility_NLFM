import unittest
from decimal import Decimal as D
from waveform_compiler import compact_plan as lab
from test_global_quadratic import fixture

class DualLoTest(unittest.TestCase):
    def config(self):
        x=fixture();x['dac']['nyquist']=[1,1]
        x['nlfm']['rf_mapping']=dict(lo_hz=[6050000000,8550000000],start_hz=6500000000,stop_hz=11500000000,seam_hz=9000000000)
        for ch in x['ch']:ch.update(start_MHz=450,stop_MHz=2950)
        return x
    def test_shared_rf_trajectory(self):
        _,r=lab.compile_compact_plan(self.config());self.assertTrue(r['digital_seam_state_exact'])
        self.assertEqual(sum(x['sample_count'] for x in r['profiles']),3200000)
        self.assertEqual(r['profiles'][1]['start_sample'],r['split_sample'])
        for ci,row in enumerate(r['profiles']):
            ph=row['segments'][0]['phase'];lo=D([6050000000,8550000000][ci])
            for local in range(0,row['sample_count'],997):
                n=row['global_sample_origin']+local
                expected=D(6500000000)+D(5000000000)*((D(n)+D('.5'))/D(3200000))**2
                actual=lab.frequency_word(ph,local)+lo
                self.assertLess(abs(actual-expected),D(27000))
                self.assertTrue(D(0)<=actual-lo<=D(3200000000))
    def test_invalid_mapping(self):
        x=self.config();x['nlfm']['rf_mapping']['lo_hz'][1]=5000000000
        with self.assertRaises(ValueError):lab.compile_compact_plan(x)
if __name__=='__main__':unittest.main()
