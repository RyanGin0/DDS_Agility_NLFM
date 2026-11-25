function m=measurePulse(c,a)
% Measure one burst on the captured signal channel, at its reference plane.
m=struct('start_frequency_hz',NaN,'end_frequency_hz',NaN,'width_s',NaN, ...
    'start_time_s',NaN,'end_time_s',NaN,'envelope_bin_s',NaN, ...
    'method','Local 50% RMS envelope crossings; spectral peaks fitted to each edge');
policy=a.resource_usage.policy;
fs=double(c.sample_rate_hz);t=c.time_s;y=c.voltage_v;
% Inspect the whole record, including off-time outside the configured pulse.
% Work in chunks to keep temporary arrays bounded for deep scope records.
bin=max(16,ceil(numel(y)/policy.max_boundary_envelope_samples));
n=floor(numel(y)/bin);
if n<8,return,end
m.envelope_bin_s=bin/fs;
env=zeros(n,1);
batch=max(1,floor(policy.chunk_samples/bin));
for k=1:batch:n
    last=min(n,k+batch-1);
    samples=reshape(double(y((k-1)*bin+1:last*bin)),bin,[]);
    env(k:last)=std(samples,1,1).';
end
smoothed=movmedian(env,3);
levels=sort(smoothed);
base=median(levels(1:max(1,ceil(.01*n))));
top=levels(end);
if top<=3*base || top<=0,return,end
threshold=base+max(.12*(top-base),base);
changes=diff([false; smoothed>threshold; false]);
first=find(changes==1); last=find(changes==-1)-1;
centers=double(t(1)) + (((1:n)'-.5)*bin-.5)/fs;
% Stay with the same pulse as the quality fit when it selected a time range.
bounds=[];
currentRecord=isfield(c,'acquisition_origin') && strcmp(c.acquisition_origin,'existing_scope_record');
explicitOrigin=isfield(a.config,'analysis_origin_explicit') && a.config.analysis_origin_explicit;
if isfield(a.parameters,'automatic_window')
    bounds=a.parameters.automatic_window.time_range_s;
elseif isfield(a.parameters,'automatic_alignment')
    bounds=a.parameters.automatic_alignment.observed_time_range_s;
elseif (~currentRecord || explicitOrigin) ...
        && ~strcmpi(a.config.mode,'HOP') && isfield(a.config,'pulse_s')
    origin=0;if isfield(a.config,'pulse_start_s'),origin=a.config.pulse_start_s;end
    bounds=origin+[0 a.config.pulse_s];
end
score=(last-first+1)*m.envelope_bin_s;
if ~isempty(bounds)
    score=min(centers(last)+m.envelope_bin_s/2,bounds(2)) ...
        -max(centers(first)-m.envelope_bin_s/2,bounds(1));
end
score(last-first<3)=0;
[overlap,j]=max(score);
if isempty(j) || overlap<=0,return,end
left=first(j);right=last(j);
% A truncated pulse can still have one individually observable edge.
dt=m.envelope_bin_s;
m.start_time_s=crossing(smoothed,centers,left,right,1,base,dt);
m.end_time_s=crossing(smoothed,centers,right,left,-1,base,dt);
if isfinite(m.start_time_s) && isfinite(m.end_time_s) && m.end_time_s>m.start_time_s
    m.width_s=m.end_time_s-m.start_time_s;
end
span=(right-left+1)*bin;
% A folded spectral peak cannot establish the physical sweep endpoints.
if max(abs([a.config.f0_hz a.config.f1_hz]))>=fs/2,return,end
m.start_frequency_hz=edgeFrequency(y,t(1),fs,m.start_time_s,1,span,policy);
m.end_frequency_hz=edgeFrequency(y,t(1),fs,m.end_time_s,-1,span,policy);
end

function edge=crossing(env,t,at,other,direction,base,dt)
edge=NaN;
% Require captured off samples and estimate the on amplitude locally so
% the two ends of a shaped or stitched sweep can have different amplitudes.
off=at-direction*(1:3);
if any(off<1 | off>numel(env)),return,end
depth=min(8,floor(abs(other-at)/2));
if depth<1,return,end
on=median(env(at+direction*(1:depth)));
quiet=median(env(off));
if on<=0 || quiet>base+.35*(on-base) || on<=quiet,return,end
level=(on+quiet)/2;
i=at;
while direction*(other-i)>0 && env(i)<level,i=i+direction;end
while i-direction>=1 && i-direction<=numel(env) && env(i-direction)>=level,i=i-direction;end
j=i-direction;
if j<1 || j>numel(env) || env(i)<=env(j) || env(i)<level,return,end
edge=t(j)+direction*dt*(level-env(j))/(env(i)-env(j));
end

function f=edgeFrequency(y,t0,fs,edge,direction,span,policy)
% Estimate the endpoint from four short, overlapping windows just inside
% that edge. Frequencies and sweep direction are measured from the signal.
f=NaN;
if ~isfinite(edge),return,end
n=min(policy.max_stft_window_samples,2^floor(log2(span/40)));
if n<16,return,end
edgeIndex=1+(edge-double(t0))*fs;
offset=ceil(n/8)+(0:3)'*floor(n/2);
if direction==1
    first=ceil(edgeIndex)+offset;
else
    first=floor(edgeIndex)-offset-n+1;
end
if min(first)<1 || max(first)+n-1>numel(y),return,end
center=first+(n-1)/2-edgeIndex;
track=zeros(4,1);window=.5-.5*cos((0:n-1)'*(2*pi/n));
nfft=4*n;
for k=1:4
    frame=double(y(first(k):first(k)+n-1));frame=frame(:)-mean(frame);
    mag=abs(fft(frame.*window,nfft));mag=mag(1:nfft/2+1);
    [peak,j]=max(mag);
    if j<=2 || j>=numel(mag) || peak<=4*median(mag(2:end)),return,end
    bins=log(max(mag(j-1:j+1),realmin));
    curve=bins(1)-2*bins(2)+bins(3);
    if curve>=0,return,end
    delta=max(-.5,min(.5,.5*(bins(1)-bins(3))/curve));
    track(k)=(j-1+delta)*fs/nfft;
end
fit=polyfit(center,track,1);
if max(abs(track-polyval(fit,center)))<=2*fs/n && fit(2)>0 && fit(2)<fs/2
    f=fit(2);
end
end
