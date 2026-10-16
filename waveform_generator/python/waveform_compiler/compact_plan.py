"""ABI 00030003 lab cold compiler.

NLFM is evaluated by its frequency shape, not a one-degree phase-fit contract.
Quadratic NLFM uses exact cubic analytic phase with Q60 finite differences.
No waveform samples or H model are stored in the demo packet.
"""
from decimal import Decimal, ROUND_FLOOR, ROUND_CEILING
import hashlib
import struct
from . import protocol as wire
from . import compiler as c

D = Decimal
FS, FC, Q = c.FS, c.FC, c.Q
PREPARE_WORDS = 33  # Provisional 32-cycle hardware budget plus one conservative word.
MAX_PROFILE_SEGMENTS = 128


def preparation_schedule(segments, latency=PREPARE_WORDS):
    """Four-entry run queue with three cold heads; no blanket min segment size.

    Job k may enter the queue when segment k-3 begins. The expander is serial;
    a following request starts at least one word after the preceding completion.
    The completion must precede the first word of k by at least one clock.
    """
    jobs=[];previous=None
    for k in range(3,len(segments)):
        request=0 if previous is None else max(previous+1,segments[k-3]['start_word'])
        ready=request+latency;deadline=segments[k]['start_word']
        jobs.append(dict(segment=k,request_word=request,ready_word=ready,deadline_word=deadline,
                         slack_words=deadline-ready))
        if ready>=deadline:
            raise ValueError('lab prefetch budget exceeded at segment%d: ready%d >= deadline%d (L=%d words)'%(k,ready,deadline,latency))
        previous=ready
    return jobs


def toward_zero(value):
    return int(value.to_integral_value(rounding=ROUND_FLOOR if value>=0 else ROUND_CEILING))


def frequency_word(phase,n):
    # Forward phase difference is the frequency of the consecutive DAC samples.
    return D(phase[1]+n*phase[2]+n*(n-1)//2*phase[3])*FS/Q


def validate_limits(cfg, rows):
    mode=cfg['mode'];groups=len(rows)//2
    if mode not in ('LFM_QUALITY','NLFM_DEMO'):raise ValueError('lab waveform mode')
    if groups!=1:raise ValueError('lab requires one independent channel pair')
    if sum(row['segment_count'] for row in rows)>256:raise ValueError('lab shared compact pools exceed256 segments')
    for i,row in enumerate(rows):
        limit=MAX_PROFILE_SEGMENTS
        if row['segment_count']>limit:raise ValueError('lab maximum%d segments/profile exceeded'%limit)
        if row['words']>200000:
            raise ValueError('independent modes maximum500us')
        row['compact_pool_offset']=0
        row['compact_pool_capacity']=limit
        row['preparation_schedule']=preparation_schedule(row['segments'])
        row['preparation_latency_words']=PREPARE_WORDS
        row['preparation_min_slack_words']=min((j['slack_words'] for j in row['preparation_schedule']),default=None)


def compile_compact_plan(cfg, correction=None):
    mode=cfg['mode']
    if mode not in ('LFM_QUALITY','NLFM_DEMO'):raise ValueError('lab waveform mode')
    if cfg.get('schema',3)!=3:raise ValueError('lab compact requires schema3')
    comp=cfg.get('compensation',mode=='LFM_QUALITY')
    if type(comp) is not bool:raise ValueError('compensation must be logical')
    if mode=='LFM_QUALITY':
        # Keep F/K/H/manual/fine/weight mathematics and LUT bytes unchanged.
        if any(ch['kind'] not in ('CW','LFM') for ch in cfg['ch']):
            raise ValueError('lab LFM_QUALITY supports only CW/LFM')
        if cfg.get('stitch',{}).get('enabled',False) and cfg['stitch'].get('target',{}).get('kind','LFM') not in ('CW','LFM'):
            raise ValueError('lab QUALITY stitch target supports only CW/LFM')
        packet,report=c._compile(cfg,correction)
        validate_limits(cfg,report['profiles'])
        report.update(lab_compact=True,required_abi_version=wire.LAB_ABI_VERSION,
                      required_capability=wire.LAB_CAPABILITY,preparation_latency_words=PREPARE_WORDS,
                      quality_algorithm='existing F/K + bound H/manual/fractional LUT + sample weights')
        return packet,report
    if comp or correction is not None:raise ValueError('lab NLFM rejects H compensation')
    if cfg.get('nlfm',{}).get('global_duration_us') is not None:
        from .quadratic_sweep import compile_global
        return compile_global(cfg)
    if cfg.get('stitch',{}).get('enabled',False):
        raise ValueError('lab demo coherent stitch/smoothfade is unsupported; LFM_QUALITY retains stitch')
    groups=[dict(id=1,ch=cfg['ch'])]
    zones=cfg.get('dac',{}).get('nyquist',[1,1])
    if len(zones)!=2 or any(z not in (1,2) for z in zones):raise ValueError('two Nyquist zones required')
    pri=c.decimal(cfg['pri_us'],'PRI')*D('1e-6');duration=c.rounded(pri*FC)
    if not D(0)<pri<=D('.001') or abs(D(duration)/FC-pri)>D('1e-15'):raise ValueError('PRI support0..1000us on2.5ns grid')
    mapping=cfg.get('mapping',{});maps=mapping.get('ch',[{}]*2)
    c.validate_phase_reference(mapping)
    if len(maps)!=2:raise ValueError('two channel mappings required')
    if 'max_frequency_error_fraction' in cfg.get('lab',{}):
        raise ValueError('frequency-fit tuning is unsupported; quadratic NLFM uses analytic cubic phase')
    profiles=[];slots=[];segments=[];rows=[];ids=set()
    for gi,group in enumerate(groups):
        gid=group['id'];channels=group['ch']
        if isinstance(gid,bool) or not isinstance(gid,int) or not 1<=gid<=32767 or gid in ids:raise ValueError('unique group id1..32767')
        if group.get('target') not in (None,[]):raise ValueError('lab demo uses independent DAC endpoints; per-group coherent RF targets require historical advanced mode')
        if len(channels)!=2:raise ValueError('two channels per group')
        enabled=wire.channel_enables(channels)
        ids.add(gid);widths=[];nominal=[];starts=[];residual=[]
        for ch in channels:
            us=c.decimal(ch['width_us'],'width');upper=500
            if not D('.16')<=us<=D(upper):raise ValueError('lab %s width support0.16..%dus'%(mode,upper))
            n=c.rounded(us*6400);widths.append(n)
            start=c.rounded(c.decimal(ch['delay_us'],'delay')*6400)
            if start<0:raise ValueError('nominal delay must be nonnegative')
            advance=c.decimal(ch.get('advance_ps',0),'advance_ps');coarse=c.rounded(advance/c.TS_PS)
            nominal.append(start);starts.append(start-coarse);residual.append((advance-coarse*c.TS_PS)*D('1e-12'))
        common=max(0,-min(starts));starts=[s+common for s in starts]
        if any(s+n>duration*16 for s,n in zip(starts,widths)):raise ValueError('waveform/fine carry exceeds PRI')
        for ci,ch in enumerate(channels):
            kind=ch['kind'];shape=ch.get('shape',cfg.get('nlfm',{}).get('shape','quadratic'))
            f0=c.decimal(ch['start_MHz'],'start')*1000000;f1=c.decimal(ch['stop_MHz'],'stop')*1000000
            gain=c.decimal(ch['amplitude'],'amplitude')
            if not D(0)<=gain<=D(1):raise ValueError('amplitude support0..1')
            for name in ('amplitude_d1','amplitude_d2','amplitude_d3'):
                if c.decimal(ch.get(name,0),name):raise ValueError('lab demo amplitude must be static')
            sign=c.decimal(maps[ci].get('phase_sign',1),'phase sign')
            if sign not in (-1,1) or c.decimal(maps[ci].get('frequency_sign',sign),'frequency sign')!=sign:
                raise ValueError('coherent frequency/phase signs required')
            trim=ch.get('phase_trim_deg',0);trim=D(0) if trim is None or trim==[] else c.decimal(trim,'RF phase trim')
            manual=c.decimal(ch.get('phase_deg',0),'manual phase')/360+trim/360/sign
            offset=c.decimal(maps[ci].get('rf_offset_hz',0),'RF offset')
            curve=c.Curve(kind,shape,f0,f1,D(widths[ci])/FS)
            band=(D(zones[ci]-1)*FS/2,D(zones[ci])*FS/2)
            if not band[0]<=min(f0,f1)<=max(f0,f1)<=band[1]:raise ValueError('frequency outside selected Nyquist image')
            endpoint_times=(residual[ci],D(widths[ci]-1)/FS+residual[ci])
            actual_endpoints=[curve.evaluate(t)[1] for t in endpoint_times]
            if not band[0]<=min(actual_endpoints)<=max(actual_endpoints)<=band[1]:raise ValueError('shifted target maps outside selected Nyquist image')
            words=(widths[ci]+15)//16;local=[];frequency_bounds=[]
            # Exact analytic finite differences; no piecewise-LFM approximation.
            values=[curve.evaluate(D(n)/FS+residual[ci])[0]+offset*residual[ci]/sign+manual for n in range(4)]
            coeff=[c.quant(values[0])]
            for order in range(3):
                values=[r-l for l,r in zip(values,values[1:])]
                coeff.append(toward_zero(values[0]*Q) if order==2 else c.quant(values[0]))
            # Round the highest changing term toward zero at a band edge.
            if kind=='LFM':coeff[2]=toward_zero((f1-f0)/(D(widths[ci])*FS)*Q)
            coeff[0]%=Q
            local.append(dict(start_word=0,length_words=words,phase=coeff,amplitude=[c.quant(gain),0,0,0]))
            n=widths[ci]-1
            bound=FS/Q*(D('.5')+(D(n) if kind=='LFM' else D(0))+
                        (D(n)*D('.5')+D(n)*(n-1)/2 if kind=='NLFM' else D(0)))
            frequency_bounds.append(float(bound))
            # Check quantized command frequency, including any interior quadratic extremum.
            for seg in local:
                valid=min(seg['length_words']*16,widths[ci]-seg['start_word']*16)
                candidates={0,max(0,valid-2)};ph=seg['phase']
                if ph[3]:
                    vertex=D('0.5')-D(ph[2])/ph[3]
                    k=int(vertex.to_integral_value(rounding=ROUND_FLOOR))
                    candidates.update(n for n in range(k-2,k+4) if 0<=n<valid-1)
                frequencies=[frequency_word(ph,n) for n in candidates]
                if not band[0]<=min(frequencies)<=max(frequencies)<=band[1]:
                    raise ValueError('quantized lab frequency leaves selected Nyquist image; endpoints were not silently clipped')
            pid=2*gid+ci;off=len(segments)
            for si,seg in enumerate(local):segments.append(wire.segment(si,seg['start_word'],seg['length_words'],seg['phase'],seg['amplitude']))
            fword=c.rounded(f0/FS*(1<<32))&0xffffffff
            profiles.append(wire.profile(pid,ci,{'CW':1,'LFM':0,'NLFM':2}[kind],words,off,len(local),local[0]['phase'],fword,0))
            rows.append(dict(group_id=gid,descriptor_id=pid,channel=ci,enabled=enabled[ci],kind=kind,shape=shape if kind=='NLFM' else '',
                sample_count=widths[ci],words=words,start_sample=starts[ci],fine=starts[ci]%16,tail=(widths[ci]-1)%16+1,
                segment_count=len(local),segments=local,advance_requested_ps=str(ch.get('advance_ps',0)),
                coarse_advance_samples=nominal[ci]-starts[ci]+common,residual_advance_ps=str(residual[ci]*D('1e12')),
                amplitude=str(gain),phase_trim_deg=str(trim),phase_trim_dac_deg=str(trim/sign),phase_sign=int(sign),
                requested_start_MHz=str(ch['start_MHz']),requested_stop_MHz=str(ch['stop_MHz']),
                dac_start_hz=str(actual_endpoints[0]),dac_last_sample_hz=str(actual_endpoints[1]),dac_end_hz=str(f1),
                frequency_fit_error_bound_hz=max(frequency_bounds),
                phase_fit_requirement='none; NLFM frequency-shape demonstration',common_origin_shift_samples=common))
        slots.append(wire.slot(gi,duration,[2*gid,2*gid+1],[s//16 for s in starts],[s%16 for s in starts],[(n-1)%16+1 for n in widths],enabled))
    validate_limits(cfg,rows)
    packet=wire.frame(profiles,slots,segments,dict(cfg,compensation=False));wire.unpack(packet)
    report=dict(schema='V108-LAB-COLD-COMPILED-3',wire_schema=3,lab_compact=True,
        coefficient_precision='Decimal80 / Q60 signed64',required_abi_version=wire.LAB_ABI_VERSION,
        required_capability=wire.LAB_CAPABILITY,sample_rate_hz=int(FS),word_rate_hz=int(FC),sample_interval_ps=str(c.TS_PS),
        profile_count=len(profiles),segment_count=len(segments),profiles=rows,stitch_enabled=False,
        preparation_latency_words=PREPARE_WORDS,nlfm_frequency_law='f0+(f1-f0)*(t/T)^2',
        content_sha256=hashlib.sha256(packet).hexdigest(),hardware_or_rf_acceptance=False)
    report.update(c.phase_reference_report())
    return packet,report
