function confirmed=pairedPulseBoundaries(c,cfg,start,duration,policy)
% For a fresh direct-DAC capture, corroborate both trigger-monitor edges
% with signal-band power. This checks pulse boundaries, not RF acceptance.
confirmed=false;
required={'scope_reference_plane','scope_capture_ch2','scope_trigger_source','scope_trigger_channel', ...
          'scope_monitor_channel','scope_signal_channel','scope_trigger_slope','scope_level_v','pri_s'};
if ~strcmp(c.source,'REAL_SCOPE') || ~all(isfield(cfg,required)) || ...
   ~strcmp(cfg.scope_reference_plane,'direct_dac') || ~isfield(c,'metadata') || ...
   ~isfield(c,'completion_verified') || ~isequal(c.completion_verified,true) || ...
   ~isfield(c,'signal_channel') || ~cfg.scope_capture_ch2 || ...
   ~strcmpi(cfg.scope_trigger_source,'CHANNEL') || ...
   cfg.scope_trigger_channel~=cfg.scope_monitor_channel || ...
   c.signal_channel~=cfg.scope_signal_channel || c.signal_channel==cfg.scope_monitor_channel
 return
end
md=c.metadata;ch=cfg.scope_monitor_channel;
if ~all(isfield(md,{'capture_id','completion_verified','channels'})) || ...
   ~strcmp(md.capture_id,c.capture_id) || ~isequal(md.completion_verified,true) || ...
   ~iscell(md.channels) || numel(md.channels)~=2
 return
end
marker=md.channels{2};t=c.time_s;fs=c.sample_rate_hz;
if ~all(isfield(marker,{'channel','time_s','voltage_v','axis_interval_s'})) || ...
   marker.channel~=ch || abs(marker.axis_interval_s*fs-1)>1e-5 || ...
   numel(marker.time_s)~=numel(t) || numel(marker.voltage_v)~=numel(t) || ...
   ~markerUnclipped(md,marker,ch)
 return
end
polarity=1;
if strcmpi(cfg.scope_trigger_slope,'NEGative'),polarity=-1;
elseif ~strcmpi(cfg.scope_trigger_slope,'POSitive'),return
end
expected=[start start+duration];
edges=nan(1,2);steps=zeros(1,2);
for k=1:2
 [edges(k),steps(k)]=markerEdge(t,marker,expected(k),duration,polarity*(-1)^(k-1),cfg.scope_level_v,fs,policy,k==1);
end
if any(~isfinite(edges)) || abs(diff(edges)-duration)>min(.05*duration,250e-9) || steps(2)<.25*steps(1)
 return
end
% Keep equal-sized on/off windows clear of the marker transitions and
% adjacent pulses. Bound the FFT work by the existing analysis policy.
gap=cfg.pri_s-duration;
offset=min([.075*duration .5*gap .5e-6]);
n=min(policy.max_stft_window_samples,floor(offset*fs));
if n<128,return,end
off=[edges(1)-offset edges(2)+offset];
% Require the expected sweep inside the pulse as well as at both edges.
% A marker with two short signal bursts cannot confirm an intact sweep.
on=[edges(1)+offset edges(1)+diff(edges)*[.25 .5 .75] edges(2)-offset];
for k=1:numel(on)
 if ~bandContrast(c,cfg,on(k),off(1+(k>3)),start,n),return,end
end
confirmed=true;
end

function yes=markerUnclipped(md,marker,ch)
yes=false;
if isfield(md,'adc_clipped_status')
 flags=md.adc_clipped_status;
 yes=isnumeric(flags) && numel(flags)>=ch && flags(ch)==0;
elseif isfield(marker,'record_evidence')
 evidence=marker.record_evidence;
 yes=all(isfield(evidence,{'clipping_known','clipped_status'})) && ...
     isequal(evidence.clipping_known,true) && isequal(evidence.clipped_status,0);
end
end

function [when,step]=markerEdge(t,marker,expected,duration,polarity,level,fs,policy,leading)
when=NaN;step=0;
radius=min([.05*duration 250e-9 policy.max_boundary_envelope_samples/(2*fs)]);
[first,last]=radarlab.sampleRange(t,expected-radius,expected+radius);
n=max(2,round(5e-9*fs));
if first<=1 || last>=numel(t) || last-first+1<4*n,return,end
time=double(t(first:last));time=time(:);
mt=double(marker.time_s(first:last));mt=mt(:);
y=double(marker.voltage_v(first:last));y=y(:);
if any(~isfinite(mt)) || any(~isfinite(y)) || any(abs(mt-time)>.1/fs),return,end
edge=polarity*(movmean(y,[0 n-1])-movmean(y,[n-1 0]));
edge=edge(n:end-n+1);
[step,at]=max(edge);
noise=1.4826*median(abs(edge-median(edge)));
if step<=max(6*noise,eps(max(abs(y)))),return,end
at=at+n-1;
if leading
 prior=polarity*(y(at-n+1:at)-level);
 next=polarity*(y(at:at+n-1)-level);
 if min(prior)>=0 || max(next)<0,return,end
end
when=time(at);
end

function passed=bandContrast(c,cfg,onCenter,offCenter,start,n)
passed=false;
fs=c.sample_rate_hz;t=c.time_s;
on=round((onCenter-double(t(1)))*fs)-(floor(n/2)-1);
off=round((offCenter-double(t(1)))*fs)-(floor(n/2)-1);
if min(on,off)<1 || max(on,off)+n-1>numel(t),return,end
rel=double(t([on on+n-1]))-start;
if isfield(cfg,'reference_time_s') && isfield(cfg,'reference_frequency_hz') && ...
   numel(cfg.reference_time_s)>=2 && numel(cfg.reference_time_s)==numel(cfg.reference_frequency_hz)
 expected=interp1(cfg.reference_time_s(:),cfg.reference_frequency_hz(:),rel,'linear',NaN);
else
 degree=1+strcmpi(cfg.mode,'NLFM');
 expected=cfg.f0_hz+(cfg.f1_hz-cfg.f0_hz)*(rel/cfg.pulse_s).^degree;
end
if any(~isfinite(expected)) || min(expected)<=0 || max(expected)>=fs/2,return,end
nfft=2^nextpow2(n);
frequency=(1:nfft/2-1)'*fs/nfft;
margin=4*fs/n;
band=frequency>=min(expected)-margin & frequency<=max(expected)+margin;
if ~any(band),return,end
window=.5-.5*cos(2*pi*(0:n-1)'/n);
inside=bandSpectrum(c.voltage_v(on:on+n-1),window,nfft);
outside=bandSpectrum(c.voltage_v(off:off+n-1),window,nfft);
[~,peak]=max(inside);
passed=band(peak) && sum(inside(band))>10*max(sum(outside(band)),realmin);
end

function power=bandSpectrum(y,window,nfft)
y=double(y(:));spectrum=fft((y-mean(y)).*window,nfft);
power=abs(spectrum(2:nfft/2)).^2;
end
