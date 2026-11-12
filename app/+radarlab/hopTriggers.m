function q=hopTriggers(c,q)
%HOPTRIGGERS Associate monitor falling edges with the scope trigger t=0.
% A low pulse spanning two chunks is one pulse, never two independent edges.
if ~strcmp(q.mode,'HOP') || ~isfield(c,'metadata') || ~isstruct(c.metadata) || ...
 ~isfield(c.metadata,'channels') || ~isfield(q,'scope_capture_ch2') || ~isequal(q.scope_capture_ch2,true),return,end
channels=c.metadata.channels;if ~iscell(channels),return,end
monitor=field(q,'scope_monitor_channel',2);[triggerSource,trigger]=radarlab.scopeTrigger(q);
idx=[];
for k=1:numel(channels)
 item=channels{k};
 if isstruct(item) && isscalar(item) && isfield(item,'channel') && isequal(item.channel,monitor),idx=k;break,end
end
if isempty(idx),return,end
z=channels{idx};
if ~all(isfield(z,{'time_s','voltage_v','axis_interval_s'})),return,end
y=z.voltage_v;t=z.time_s;
if ~isnumeric(y) || ~isreal(y) || ~isvector(y) || ~isnumeric(t) || ~isreal(t) || ~isvector(t) || numel(y)~=numel(t) || isempty(y),return,end
period=field(q,'dwell_s',NaN);dt=z.axis_interval_s;
if ~finitePositive(period) || ~finitePositive(dt),return,end
policy=radarlab.analysisPolicy(q);N=numel(y);low=Inf;high=-Inf;
% Preserve the original every-64th-sample threshold, without a long copy.
for first=1:policy.chunk_samples:N
 last=min(N,first+policy.chunk_samples-1);firstSample=1+ceil((first-1)/64)*64;
 sample=double(y(firstSample:64:last));
 if ~isempty(sample),low=min(low,min(sample));high=max(high,max(sample));end
end
if ~isfinite(low) || ~isfinite(high) || high-low<.1,return,end
level=low+.3*(high-low);runStart=0;previousLow=false;previousEligible=-Inf;
detected=0;anchored=false;anchorCount=0;retained=zeros(policy.max_hop_edges,1);retainedCount=0;
previousTime=-Inf;
for first=1:policy.chunk_samples:N
 last=min(N,first+policy.chunk_samples-1);block=double(y(first:last));tx=double(t(first:last));
 if any(~isfinite(block)) || any(~isfinite(tx)) || tx(1)<=previousTime || any(diff(tx)<=0),return,end
 previousTime=tx(end);mask=block(:)<level;transition=diff([previousLow;mask]);events=find(transition~=0);
 for j=1:numel(events)
  at=first+events(j)-1;
  if transition(events(j))==1,runStart=at;else,acceptRun(runStart,at-1);end
 end
 previousLow=mask(end);
end
if previousLow,acceptRun(runStart,N);end
if ~anchored || retainedCount<257,return,end
boundaries=retained(1:257);
if any(abs(diff(boundaries)-period)>.02*period),return,end
q.hop_trigger_times_s=boundaries(:)';q.dwell_s=period;
q.hop_all_trigger_times_s=retained(1:retainedCount)';
q.hop_trigger_evidence=struct('source',sprintf('CAPTURE_CH%d',monitor), ...
 'monitor_channel',monitor,'trigger_channel',trigger,'trigger_source',triggerSource,'capture_source',field(c,'source','UNKNOWN'), ...
 'falling_level_v',level,'first_edge_time_s',boundaries(1), ...
 'association',sprintf('last CH%d falling edge before %s trigger t=0; original instrument axis unchanged',monitor,triggerSource), ...
 'all_detected_edges',detected,'edges_after_anchor',anchorCount,'retained_edges',retainedCount, ...
 'maximum_retained_edges',policy.max_hop_edges,'edges_limited',anchorCount>retainedCount, ...
 'chunk_samples',policy.chunk_samples);

 function acceptRun(firstSample,lastSample)
  width=(lastSample-firstSample+1)*dt;
  if width<.02*period || width>.3*period,return,end
  edge=double(t(firstSample));eligible=edge-previousEligible>.4*period;previousEligible=edge;
  if ~eligible,return,end
  detected=detected+1;
  if edge<=0 && edge>=-period
   anchored=true;retainedCount=1;retained(1)=edge;anchorCount=1;
  elseif anchored && edge>0
   anchorCount=anchorCount+1;
   if retainedCount<policy.max_hop_edges,retainedCount=retainedCount+1;retained(retainedCount)=edge;end
  end
 end
end
function yes=finitePositive(x),yes=isnumeric(x) && isreal(x) && isscalar(x) && isfinite(x) && x>0;end
function value=field(s,name,fallback),if isfield(s,name),value=s.(name);else,value=fallback;end,end
