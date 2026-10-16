"""One globally quantized 0..Fs quadratic, split at the Nyquist crossing.

Uses the existing two-profile LAB ABI. No smoothfade, H model or FPGA change.
"""
from copy import deepcopy
from decimal import Decimal as D
import hashlib
from . import compiler as c, protocol as wire


def advance(p, n):
    return [(p[0]+n*p[1]+n*(n-1)//2*p[2]+n*(n-1)*(n-2)//6*p[3]) % c.Q,
            p[1]+n*p[2]+n*(n-1)//2*p[3], p[2]+n*p[3], p[3]]


def compile_global(cfg):
    from .compact_plan import compile_compact_plan, toward_zero, frequency_word
    if cfg['mode'] != 'NLFM_DEMO' or cfg.get('stitch',{}).get('enabled',False):
        raise ValueError('global quadratic requires NLFM_DEMO without smoothfade')
    rf=cfg.get('nlfm',{}).get('rf_mapping')
    zones=[1,1] if rf else [1,2]
    if cfg.get('dac',{}).get('nyquist') != zones:
        raise ValueError('global quadratic Nyquist mapping mismatch')
    f0,f1,cross=D(0),c.FS,c.FS/2
    offsets=[D(0),D(0)]
    endpoints=[[0,3200],[3200,6400]]
    if rf:
        lo=[c.decimal(x,'LO') for x in rf['lo_hz']]
        start,stop,seam=[c.decimal(rf[k],k) for k in ('start_hz','stop_hz','seam_hz')]
        if len(lo)!=2 or not start<seam<stop:raise ValueError('ascending two-LO RF mapping required')
        f0,f1,cross=start-lo[0],stop-lo[0],seam-lo[0]
        offsets=[D(0),lo[1]-lo[0]]
        endpoints=[[(start-lo[0])/1000000,(seam-lo[0])/1000000],[(seam-lo[1])/1000000,(stop-lo[1])/1000000]]
        if any(not D(0)<=x<=D(3200) for row in endpoints for x in row):raise ValueError('RF windows exceed Nyq1')
    us=c.decimal(cfg['nlfm']['global_duration_us'],'global duration')
    if not D(1)<=us<=D(500):raise ValueError('global quadratic duration 1..500us')
    count=c.rounded(us*6400)
    curve=c.Curve('NLFM','quadratic',f0,f1,D(count)/c.FS)
    values=[curve.evaluate(D(n)/c.FS)[0] for n in range(4)]
    phase=[c.quant(values[0])]
    for order in range(3):
        values=[r-l for l,r in zip(values,values[1:])]
        phase.append(toward_zero(values[0]*c.Q) if order==2 else c.quant(values[0]))
    lo,hi=0,count
    while lo<hi:
        mid=(lo+hi)//2
        if frequency_word(phase,mid)<cross:lo=mid+1
        else:hi=mid
    split=lo
    if not 0<split<count:raise ValueError('global quadratic has no Nyquist crossing')
    local=deepcopy(cfg);del local['nlfm']['global_duration_us']
    # The channel table is a required explicit declaration, not silently ignored.
    for ci,ch in enumerate(local['ch']):
        if c.decimal(ch['width_us'],'width')!=us:
            raise ValueError('global mode: both table widths declare the total global duration')
        if ch['kind']!='NLFM' or ch.get('shape','quadratic')!='quadratic' or not ch.get('enabled',True):
            raise ValueError('global quadratic requires two enabled quadratic NLFM channels')
        for key in ('advance_ps','phase_deg','phase_trim_deg','delay_us'):
            if c.decimal(ch.get(key,0) or 0,key)!=0:
                raise ValueError('global quadratic first experiment requires zero '+key)
        if [c.decimal(ch[k],k) for k in ('start_MHz','stop_MHz')] != endpoints[ci]:
            raise ValueError('global quadratic endpoints must be 0/3200 and 3200/6400 MHz')
        ch['width_us']=str(D(split if ci==0 else count-split)/6400)
        ch['delay_us']=str(D(0 if ci==0 else split)/6400)
    _,report=compile_compact_plan(local)
    profiles=[];segments=[]
    for ci,row in enumerate(report['profiles']):
        start=0 if ci==0 else split
        ph=advance(phase,start)
        shift=c.quant(offsets[ci]/c.FS)
        ph[0]=(ph[0]-start*shift)%c.Q;ph[1]-=shift
        seg=row['segments'][0];seg['phase']=ph
        frequencies=[frequency_word(ph,n) for n in (0,row['sample_count']-1)]
        band=(D(0),c.FS/2) if rf else (D(ci)*c.FS/2,D(ci+1)*c.FS/2)
        if not band[0]<=min(frequencies)<=max(frequencies)<=band[1]:
            raise ValueError('global quantized frequency outside selected Nyquist zone')
        row.update(dac_start_hz=str(frequencies[0]),dac_last_sample_hz=str(frequencies[1]),
                   global_sample_origin=start,
                   frequency_fit_error_bound_hz=float(c.FS/c.Q*(D('.5')+D(count)/2+D(count)*(count-1)/2)),
                   phase_fit_requirement='exact shared Q60 recurrence; not RF phase acceptance')
        segments.append(wire.segment(0,0,row['words'],ph,seg['amplitude']))
        profiles.append(wire.profile(row['descriptor_id'],ci,2,row['words'],ci,1,ph,
                        c.rounded(frequencies[0]/c.FS*(1<<32))&0xffffffff,0))
    rows=report['profiles'];duration=c.rounded(c.decimal(local['pri_us'],'PRI')*400)
    slots=[wire.slot(0,duration,[r['descriptor_id'] for r in rows],
           [r['start_sample']//16 for r in rows],[r['fine'] for r in rows],[r['tail'] for r in rows])]
    packet=wire.frame(profiles,slots,segments,local);wire.unpack(packet)
    report.update(global_quadratic=True,global_duration_us=str(D(count)/6400),global_sample_count=count,
                  global_initial_state=phase,split_sample=split,split_us=str(D(split)/6400),
                  digital_seam_state_exact=advance(rows[0]['segments'][0]['phase'],split)==[(rows[1]['segments'][0]['phase'][0]+split*c.quant(offsets[1]/c.FS))%c.Q,rows[1]['segments'][0]['phase'][1]+c.quant(offsets[1]/c.FS),*rows[1]['segments'][0]['phase'][2:]],
                  rf_mapping=rf,
                  content_sha256=hashlib.sha256(packet).hexdigest(),analog_seam_validated=False)
    return packet,report
