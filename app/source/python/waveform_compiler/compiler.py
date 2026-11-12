"""Decimal80 cold compiler for bounded, online 16-lane waveform generation.

No transport or H(f) access. Real-time profiles contain cubic finite differences,
not stored samples. All parameter-derived math completes before a plan is sent.
"""
from decimal import Decimal, localcontext, ROUND_HALF_UP, ROUND_FLOOR, ROUND_CEILING
from bisect import bisect_right
import hashlib
import math
import struct
from . import protocol as wire

D = Decimal
FS = D(6400000000)
FC = D(400000000)
TS_PS = D('156.25')
Q = 1 << 60
PI = D('3.14159265358979323846264338327950288419716939937510582097494459230781640628620899')


def decimal(value, label):
    if isinstance(value, bool): raise ValueError(label + ': finite number required')
    try: out = D(str(value))
    except Exception as exc: raise ValueError(label + ': finite number required') from exc
    if not out.is_finite(): raise ValueError(label + ': finite number required')
    return out


def rounded(value):
    return int(value.to_integral_value(rounding=ROUND_HALF_UP))


def quant(value):
    return rounded(value * Q)


class Curve:
    """Integrated analytic phase in turns, with frequency and derivative."""
    def __init__(self, kind, shape, f0, f1, duration, phase=0, origin=0):
        self.kind, self.shape = kind, shape
        self.f0, self.f1, self.T = f0, f1, duration
        self.phase, self.origin = phase, origin
        if duration <= 0: raise ValueError('duration must be positive')
        if kind == 'CW' and f0 != f1: raise ValueError('CW requires equal endpoints')
        if kind not in ('CW','LFM','NLFM'): raise ValueError('waveform must be CW/LFM/NLFM')
        if kind == 'NLFM' and shape != 'quadratic':
            raise ValueError('NLFM supports only quadratic frequency')

    def evaluate(self, time):
        t=time-self.origin; b=self.f1-self.f0
        if self.kind == 'CW': return self.phase+self.f0*t,self.f0,D(0)
        if self.kind == 'LFM':
            k=b/self.T
            return self.phase+self.f0*t+k*t*t/2,self.f0+k*t,k
        return self.phase+self.f0*t+b*t**3/(3*self.T*self.T),self.f0+b*(t/self.T)**2,2*b*t/(self.T*self.T)

    def max_fourth(self, left, right):
        return D(0)


def coefficients(p0, p1, derivative0, derivative1, count):
    """Hermite cubic -> exact sample finite differences, then Q60 rounding."""
    n=D(count); delta=p1-p0
    c2=(3*delta-(2*derivative0+derivative1)*n)/(n*n)
    c3=(-2*delta+(derivative0+derivative1)*n)/(n*n*n)
    return [quant(p0),quant(derivative0+c2+c3),quant(2*c2+6*c3),quant(6*c3)]


def polynomial(values, n):
    return values[0]+n*values[1]+n*(n-1)//2*values[2]+n*(n-1)*(n-2)//6*values[3]


def integer_extrema(values, samples):
    """Examine polynomial endpoints and neighborhoods of derivative roots."""
    candidates={0,max(0,samples-1)}
    a0,a1,a2,a3=values
    aa=D(a3)/2; bb=D(a2)-D(a3); cc=D(a1)-D(a2)/2+D(a3)/3
    roots=[]
    if aa == 0:
        if bb != 0: roots=[-cc/bb]
    else:
        discriminant=bb*bb-4*aa*cc
        if discriminant >= 0:
            roots=[(-bb-discriminant.sqrt())/(2*aa),(-bb+discriminant.sqrt())/(2*aa)]
    for r in roots:
        k=int(r.to_integral_value(rounding=ROUND_FLOOR))
        candidates.update(n for n in range(k-2,k+4) if 0<=n<samples)
    evaluated=[polynomial(values,n) for n in candidates]
    return min(evaluated),max(evaluated)


def global_hermite(curve, left, right):
    """One shared final-RF approximation; adaptive intervals on a word grid.

    The 2048-word cap preserves the existing Q60 rounding budget. A local
    word crossing one of these boundaries is compiled separately as a C1
    guard; it never substitutes a independently fitted profile-wide curve.
    """
    first=int((left*FC).to_integral_value(rounding=ROUND_FLOOR))
    last=int((right*FC).to_integral_value(rounding=ROUND_CEILING))
    pieces=[]
    while first<last:
        low,high=1,min(2048,last-first)
        t0=D(first)/FC
        while low<high:
            count=(low+high+1)//2;h=D(count)/FC
            bound=curve.max_fourth(t0,t0+h)*h**4/384*360
            if bound<=D('.8'):low=count
            else:high=count-1
        h=D(low)/FC;t1=t0+h;p0,f0,_=curve.evaluate(t0);p1,f1,_=curve.evaluate(t1)
        bound=curve.max_fourth(t0,t1)*h**4/384
        if bound*360>D('.8'):raise ValueError('global phase needs sub-word intervals beyond the phase budget')
        delta=p1-p0
        pieces.append(dict(left=t0,right=t1,phase=[p0,f0,(3*delta-(2*f0+f1)*h)/(h*h),
                    (-2*delta+(f0+f1)*h)/(h*h*h)],error=bound))
        first+=low
    return pieces


def shared_value(pieces, time):
    index=min(len(pieces)-1,max(0,bisect_right([p['left'] for p in pieces],time)-1))
    piece=pieces[index];x=time-piece['left'];a0,a1,a2,a3=piece['phase']
    return a0+a1*x+a2*x*x+a3*x**3,a1+2*a2*x+3*a3*x*x,index


def validate_phase_reference(mapping):
    """LO phase is declared at actual DAC frame t_emit=0, never a trigger epoch."""
    if not isinstance(mapping, dict) or mapping.get('phase_reference', 'dac_frame') != 'dac_frame':
        raise ValueError('mapping.phase_reference must be dac_frame; engine/trigger epochs are unsupported')
    return 'dac_frame'


def phase_reference_report():
    return dict(phase_reference='dac_frame',phase_reference_origin='actual DAC frame t_emit=0',
                target_origin_semantics='origin_s shifts only the RF trajectory integral',
                external_lo_epoch='NOT_BOUND')


def compile_config(cfg, correction=None):
    with localcontext() as context:
        context.prec=80
        for owner in (cfg, cfg.get('stitch', {}), cfg.get('quality', {})):
            if 'mapping' in owner:validate_phase_reference(owner['mapping'])
        lab = cfg.get('lab', {})
        if not isinstance(lab, dict) or type(lab.get('enabled', False)) is not bool:
            raise ValueError('lab.enabled must be logical')
        if lab.get('enabled', False):
            from .compact_plan import compile_compact_plan
            return compile_compact_plan(cfg, correction)
        return _compile(cfg,correction)


def _compile(cfg, correction):
    if cfg.get('mode')=='AGILE':
        raise ValueError('Waveform-group AGILE has been removed; use CWQ2 frequency hopping')
    mode=cfg['mode']; comp=cfg.get('compensation',mode=='LFM_QUALITY')
    if type(comp) is not bool: raise ValueError('compensation must be logical')
    if comp and (mode!='LFM_QUALITY' or correction is None): raise ValueError('QUALITY requires verified bound correction image')
    zones=cfg.get('dac',{}).get('nyquist',[1,1])
    if len(zones)!=2 or any(z not in (1,2) for z in zones):raise ValueError('two Nyquist zones required')
    pri=decimal(cfg['pri_us'],'PRI')*D('1e-6')
    if not D(0)<pri<=D('.001'):raise ValueError('PRI support 0..1000us')
    duration=rounded(pri*FC)
    if abs(D(duration)/FC-pri)>D('1e-15'):raise ValueError('PRI requires 2.5ns grid')
    groups=[dict(id=1,ch=cfg['ch'])]
    stitch=cfg.get('stitch',{}); stitching=bool(stitch.get('enabled',False))
    mapping=stitch.get('mapping',cfg.get('mapping',{}))
    validate_phase_reference(mapping)
    mapchannels=mapping.get('ch',[dict(rf_offset_hz=0,frequency_sign=1,phase_sign=1,phase_offset_rad=0)]*2)
    if len(mapchannels)!=2:raise ValueError('two explicit channel mappings required')
    if stitching and 'mapping' not in stitch:raise ValueError('stitch requires an identified mapping')
    if stitching and (not mapping.get('reference_plane') or not mapping.get('link_id')):raise ValueError('stitch mapping identity/reference_plane required')
    profiles=[];slots=[];segments=[];rows=[];ids=set();lut=b''
    if correction:
        if len(correction)<128 or correction[:4]!=b'DPD1':raise ValueError('invalid correction image')
        lut=bytes(correction[128:])
    for gi,group in enumerate(groups):
        gid=group['id']
        if isinstance(gid,bool) or not isinstance(gid,int) or not 1<=gid<=32767 or gid in ids:raise ValueError('unique group id1..32767')
        ids.add(gid); channels=group['ch']
        if len(channels)!=2:raise ValueError('two channels per group')
        enabled=wire.channel_enables(channels)
        if stitching and not all(enabled):
            raise ValueError('coherent stitch requires both channels enabled; turn stitch off for single-channel observation')
        target=None;t=None;target_source='shared'
        if stitching:
            t=group.get('target') if mode=='AGILE' else None
            if t is None or t==[]:t=stitch.get('target')
            else:target_source='group'
            if not isinstance(t,dict):raise ValueError('stitch requires an RF target for each group or a shared fallback')
            target=Curve(t.get('kind','LFM'),t.get('shape','quadratic'),decimal(t['start_hz'],'target start'),decimal(t['stop_hz'],'target stop'),
                         decimal(t['duration_s'],'target duration'),decimal(t.get('phase0_rad',0),'target phase')/(2*PI),decimal(t.get('origin_s',0),'target origin'))
            if t.get('reference_plane')!=mapping.get('reference_plane'):raise ValueError('target/mapping reference plane mismatch')
        widths=[];nominal=[];starts=[];residual=[]
        for ch in channels:
            requested_gain=decimal(ch['amplitude'],'amplitude')
            if not D(0)<=requested_gain<=D(1):raise ValueError('amplitude support0..1')
            us=decimal(ch['width_us'],'width')
            if not D('.16')<=us<=D(500):raise ValueError('width support0.16..500us')
            count=rounded(us*6400)
            widths.append(count)
            start=rounded(decimal(ch['delay_us'],'delay')*6400)
            if start<0:raise ValueError('nominal delay must be nonnegative')
            nominal.append(start)
            advance=decimal(ch.get('advance_ps',0),'advance_ps');coarse=rounded(advance/TS_PS)
            starts.append(start-coarse);residual.append((advance-coarse*TS_PS)*D('1e-12'))
        common_shift=max(0,-min(starts));starts=[s+common_shift for s in starts]
        if any(s+n>duration*16 for s,n in zip(starts,widths)):raise ValueError('waveform/fine carry exceeds PRI')
        overlap=(max(starts),min(s+n for s,n in zip(starts,widths)))
        if stitching and overlap[0]>=overlap[1]:raise ValueError('stitch requires actual overlapping samples for crossfade')
        if stitching and (starts[0]>starts[1] or starts[0]+widths[0]>starts[1]+widths[1]):raise ValueError('stitch requires left then right channel supports')
        final_starts=[D(nominal[ci])/FS+residual[ci] for ci in range(2)]
        final_overlap=(max(final_starts),min(t+D(n)/FS for t,n in zip(final_starts,widths)))
        if stitching and final_overlap[0]>=final_overlap[1]:raise ValueError('stitch requires overlap at the compensated final RF plane')
        shared=[]
        if stitching and not comp:
            shared=global_hermite(target,min(final_starts),max(t+D((n+15)//16*16)/FS for t,n in zip(final_starts,widths)))
        def amplitude(channel,time):
            gain=D(1) if comp else decimal(channels[channel]['amplitude'],'amplitude')
            if not 0<=gain<=1:raise ValueError('amplitude support0..1')
            if not stitching:return gain,D(0)
            start,end=final_overlap
            if time<=start:return (gain if channel==0 else D(0)),D(0)
            if time>=end:return (D(0) if channel==0 else gain),D(0)
            u=(time-start)/(end-start);w=3*u*u-2*u*u*u;dw=(6*u-6*u*u)/(end-start)
            return gain*((1-w) if channel==0 else w),gain*((-dw) if channel==0 else dw)
        # Both profiles use the same conservative phase mesh spacing and global
        # overlap knots; sub-word knots are fitted with C1 endpoint constraints.
        max_fourth=D(0)
        for ci,ch in enumerate(channels):
            if target:curve=target
            else:curve=Curve(ch['kind'],ch.get('shape',cfg.get('nlfm',{}).get('shape','quadratic')),
                            decimal(ch['start_MHz'],'start')*1000000,decimal(ch['stop_MHz'],'stop')*1000000,D(widths[ci])/FS)
            left=D(nominal[ci])/FS+residual[ci] if target else residual[ci]
            max_fourth=max(max_fourth,curve.max_fourth(left,left+D(widths[ci])/FS))
        mesh=2048
        if max_fourth:
            maximum_h=(D('0.8')/360*384/max_fourth).sqrt().sqrt()
            mesh=min(mesh,max(1,int((maximum_h*FC).to_integral_value(rounding=ROUND_FLOOR))))
        group_rows=[]
        for ci,ch in enumerate(channels):
            kind=ch['kind'];shape=ch.get('shape',cfg.get('nlfm',{}).get('shape','quadratic'))
            if comp and kind not in ('CW','LFM'):raise ValueError('QUALITY raw F/K requires CW/LFM')
            if comp and target and target.kind not in ('CW','LFM'):raise ValueError('QUALITY global target requires CW/LFM')
            output_kind=target.kind if target else kind
            output_shape=target.shape if target and target.kind=='NLFM' else shape if output_kind=='NLFM' else ''
            f0=decimal(ch['start_MHz'],'start')*1000000;f1=decimal(ch['stop_MHz'],'stop')*1000000
            band=(D(zones[ci]-1)*FS/2,D(zones[ci])*FS/2)
            if not band[0]<=min(f0,f1)<=max(f0,f1)<=band[1]:raise ValueError('frequency outside selected Nyquist image')
            curve=target or Curve(kind,shape,f0,f1,D(widths[ci])/FS)
            m=mapchannels[ci];offset=decimal(m.get('rf_offset_hz',0),'RF offset')
            sign_value=decimal(m.get('phase_sign',1),'phase sign');frequency_sign=decimal(m.get('frequency_sign',sign_value),'frequency sign')
            if sign_value not in (-1,1) or frequency_sign!=sign_value:raise ValueError('coherent frequency/phase signs required')
            sign=int(sign_value)
            phase_offset=decimal(m.get('phase_offset_rad',0),'mapping phase')/(2*PI)
            manual=decimal(ch.get('phase_deg',0),'manual phase')/360
            trim_value=ch.get('phase_trim_deg',0)
            rf_trim=D(0) if trim_value is None or trim_value==[] else decimal(trim_value,'RF phase trim')
            if rf_trim and not comp:manual+=rf_trim/360/sign
            totalwords=(widths[ci]+15)//16
            # The common RF target must actually map into the selected DAC
            # image. User endpoint fields alone cannot certify that mapping.
            times=(D(nominal[ci])/FS+residual[ci],D(nominal[ci]+widths[ci]-1)/FS+residual[ci]) if target else (residual[ci],D(widths[ci]-1)/FS+residual[ci])
            actual_f=[(curve.evaluate(t)[1]-offset)/sign if target else curve.evaluate(t)[1] for t in times]
            if not band[0]<=min(actual_f)<=max(actual_f)<=band[1]:
                raise ValueError('shifted target maps outside selected Nyquist image')
            # Corrected quality phase is intentionally raw F/K only. Its LUT
            # carries manual/joint/fractional/model phase exactly once.
            fword=rounded(f0/FS*(1<<32))&0xffffffff
            if target and not comp:fword=rounded(actual_f[0]/FS*(1<<32))&0xffffffff
            kval=rounded((f1-f0)/(D(widths[ci])/FS)*(1<<48)/(2*FS*FS))
            if comp and not -(1<<31)<=kval<(1<<31):raise ValueError('signed F/K slope overflow')
            def phase_at(sample):
                local=D(sample)/FS
                if comp:
                    return D(sample)*fword/(1<<32)+D(sample)**2*kval/(1<<48),D(fword)/(1<<32)+2*D(sample)*kval/(1<<48)
                if target:
                    time=D(nominal[ci]+sample)/FS+residual[ci]
                    # Desired RF target and LO share the actual DAC frame origin.
                    # LO includes coarse shift, but never subtracts target.origin_s.
                    p,f,_=shared_value(shared,time);actual=D(starts[ci]+sample)/FS
                    return (p-offset*actual-phase_offset)/sign+manual,(f-offset)/sign/FS
                p,f,_=curve.evaluate(local+residual[ci])
                # No stitch: user's endpoints remain selected positive DAC
                # image. Exact shift in final RF adds the LO constant too.
                return p+offset*residual[ci]/sign+manual,f/FS
            knots={0,totalwords} if shared else set(range(0,totalwords,mesh))
            knots.add(totalwords)
            if shared:
                for piece in shared[:-1]:
                    position=(piece['right']-final_starts[ci])*FC
                    for word in (int(position.to_integral_value(rounding=ROUND_FLOOR)),int(position.to_integral_value(rounding=ROUND_CEILING))):
                        if 0<word<totalwords:knots.add(word)
            if stitching:
                for edge in final_overlap:
                    position=(edge-final_starts[ci])*FC
                    for word in (math.floor(position),math.ceil(position)):
                        if 0<word<totalwords:knots.add(word)
            knots=sorted(knots);local_segments=[];errors=[];amp_errors=[];guard_count=0
            def make(left,right):
                nonlocal guard_count
                count=(right-left)*16;p0,f_a=phase_at(left*16);p1,f_b=phase_at(right*16)
                phase=coefficients(p0,p1,f_a,f_b,count);phase[0]%=Q
                t0=(final_starts[ci]+D(left*16)/FS) if stitching else D(starts[ci]+left*16)/FS
                t1=(final_starts[ci]+D(right*16)/FS) if stitching else D(starts[ci]+right*16)/FS
                a0,da0=amplitude(ci,t0);a1,da1=amplitude(ci,t1)
                amp=coefficients(a0,a1,da0/FS,da1/FS,count)
                # Runtime computes every lane before tail-valid masking. The
                # final padded lanes therefore need the same legal range.
                low,high=integer_extrema(amp,count)
                if (low<0 or high>Q) and right-left>1:
                    mid=(left+right)//2;make(left,mid);make(mid,right);return
                if low<0 or high>Q:
                    # At a sub-word C1 transition, nearest Q60 polynomial may
                    # miss the plateau by tiny units. Shift the bounded cubic
                    # within the physical domain and report the shift.
                    if high-low>Q:raise ValueError('amplitude segment cannot be bounded')
                    amp[0]+=max(0,-low);amp[0]-=max(0,high+max(0,-low)-Q)
                if stitching:
                    # Word-only segments approximate a subword plateau edge.
                    # Bound that actual fit rather than silently stretching a
                    # very short requested crossfade across the whole word.
                    candidates={0,count-1}
                    for edge in final_overlap:
                        position=rounded((edge-t0)*FS)
                        if 0<position<count:
                            candidates.update(range(max(0,position-16),min(count,position+16)))
                    fit_error=max(abs(D(polynomial(amp,n))/Q-amplitude(ci,t0+D(n)/FS)[0]) for n in candidates)
                    quant_error=D(1+count+count*(count-1)//2+count*(count-1)*(count-2)//6)/(2*Q)
                    amp_error=fit_error+quant_error
                    amp_budget=decimal(stitch.get('max_amplitude_error_uq16',16),'amplitude fit budget')
                    if amp_budget<=0 or amp_error>amp_budget/65536:
                        raise ValueError('subsample overlap envelope exceeds UQ16 fit budget; increase overlap duration')
                    amp_errors.append(float(amp_error*65536))
                local_segments.append(dict(start_word=left,length_words=right-left,phase=phase,amplitude=amp))
                h=D(count)/FS
                tleft=(D(nominal[ci]+left*16)/FS if target else D(left*16)/FS)+residual[ci]
                tright=(D(nominal[ci]+right*16)/FS if target else D(right*16)/FS)+residual[ci]
                n=count-1
                coefficient_error=D(1+n+n*(n-1)//2+n*(n-1)*(n-2)//6)/(2*Q)
                phase32_error=D(1)/(1<<33)
                model_error=curve.max_fourth(tleft,tright)*h**4/384
                is_guard=False
                if shared:
                    sp0,sf0,index=shared_value(shared,tleft)
                    if tright<=shared[index]['right']:
                        model_error=shared[index]['error']
                    else:
                        is_guard=True;guard_count+=1
                        sp1,sf1,_=shared_value(shared,tright)
                        exact0,ef0,_=curve.evaluate(tleft);exact1,ef1,_=curve.evaluate(tright)
                        # Hermite basis: h00+h01=1 and |h10|+|h11|<=1/4.
                        # This bounds the guard against the original analytic
                        # target, including shared endpoint/slope errors.
                        model_error+=max(abs(sp0-exact0),abs(sp1-exact1))+h*max(abs(sf0-ef0),abs(sf1-ef1))/4
                error=(model_error+coefficient_error+phase32_error)*360
                if shared and error>D(1):raise ValueError('shared global phase guard exceeds one-degree analytic budget')
                errors.append(float(error))
                local_segments[-1]['shared_phase_guard']=is_guard
                local_segments[-1]['phase_error_bound_deg']=float(error)
                if shared:
                    local_segments[-1]['shared_phase_interval_indexes']=[index,shared_value(shared,tright)[2]]
                    local_segments[-1]['analytic_phase_error_bound_deg']=float(model_error*360)
            for left,right in zip(knots,knots[1:]):make(left,right)
            if len(local_segments)>512:raise ValueError('maximum512 segments/profile; reduce requested curve ratio or duration')
            seg_offset=len(segments)
            for si,seg in enumerate(local_segments):
                segments.append(wire.segment(si,seg['start_word'],seg['length_words'],seg['phase'],seg['amplitude']))
            pid=2*gid+ci; lut_offset=lut_length=lut_hold=0
            if comp:
                old=struct.unpack_from('<8I',correction,48+ci*32)
                if old[1:4]!=(totalwords,fword,kval&0xffffffff):raise ValueError('correction F/K/sample width mismatch')
                lut_hold,lut_length,lut_offset=old[4:7]
            profile_kind=kind if comp else output_kind
            profile_shape=shape if comp else output_shape
            profiles.append(wire.profile(pid,ci,{'CW':1,'LFM':0,'NLFM':2}[profile_kind],totalwords,
                                         seg_offset,len(local_segments),local_segments[0]['phase'],fword,(kval&0xffffffff) if comp else 0,lut_offset,lut_length,lut_hold))
            row=dict(group_id=gid,descriptor_id=pid,channel=ci,enabled=enabled[ci],kind=output_kind,shape=output_shape,sample_count=widths[ci],words=totalwords,
                     start_sample=starts[ci],fine=starts[ci]%16,tail=(widths[ci]-1)%16+1,segment_count=len(local_segments),
                     advance_requested_ps=str(ch.get('advance_ps',0)),coarse_advance_samples=nominal[ci]-starts[ci]+common_shift,
                     residual_advance_ps=str(residual[ci]*D('1e12')),amplitude=str(ch['amplitude']),
                     phase_trim_deg=str(rf_trim),phase_trim_dac_deg=str(rf_trim/sign),phase_sign=sign,
                     phase_error_bound_deg=max(errors,default=0),amplitude_fit_error_bound_uq16=max(amp_errors,default=0),segments=local_segments)
            if stitching:
                mathematical_end=final_starts[ci]+D(widths[ci])/FS
                rf_f=[curve.evaluate(t)[1] for t in (times[0],times[1],mathematical_end)]
                dac_f=[(f-offset)/sign for f in rf_f]
                row.update(weight_time_coordinate='final_rf_tau_nominal_plus_residual',
                           weight_overlap_s=[str(x) for x in final_overlap],
                           weight_start_s=str(final_starts[ci]),shared_global_phase_intervals=len(shared),
                           common_origin_shift_samples=common_shift,
                           shared_global_phase_guard_segments=guard_count,
                           shared_global_phase_source='one group Hermite approximation, restricted per window; bounded C1 guards only',
                           target_kind=output_kind,target_shape=output_shape,
                           target=t,target_source=target_source,
                           rf_start_hz=str(rf_f[0]),rf_last_sample_hz=str(rf_f[1]),rf_end_hz=str(rf_f[2]),
                           dac_start_hz=str(dac_f[0]),dac_last_sample_hz=str(dac_f[1]),dac_end_hz=str(dac_f[2]),
                           requested_kind=kind,requested_shape=shape,
                           requested_start_MHz=str(ch['start_MHz']),requested_stop_MHz=str(ch['stop_MHz']))
            group_rows.append(row);rows.append(row)
        slots.append(wire.slot(gi,duration,[2*gid,2*gid+1],[s//16 for s in starts],[s%16 for s in starts],[(n-1)%16+1 for n in widths],enabled))
    cfg=dict(cfg,compensation=comp)
    packet=wire.frame(profiles,slots,segments,cfg,lut);wire.unpack(packet)
    report=dict(schema='V108-COLD-COMPILED-3',wire_schema=3,coefficient_precision='Decimal80 / Q60 signed64',
                sample_rate_hz=int(FS),word_rate_hz=int(FC),sample_interval_ps=str(TS_PS),profile_count=len(profiles),
                segment_count=len(segments),profiles=rows,stitch_enabled=stitching,
                content_sha256=hashlib.sha256(packet).hexdigest(),hardware_or_rf_acceptance=False)
    report.update(phase_reference_report())
    return packet,report
