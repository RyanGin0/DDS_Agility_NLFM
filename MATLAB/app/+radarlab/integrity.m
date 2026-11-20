function r=integrity(c,cfg)
%INTEGRITY Eligibility and explicit evidence states, never RF acceptance.
% Temporary statistics arrays are bounded; original capture arrays are read only.
p=radarlab.analysisPolicy(cfg);
evidence=struct('clipping','unknown','analog_bandwidth','unknown', ...
 'reference_model','unknown','capture_completion','unknown', ...
 'physical_connection','unknown','calibration','unknown');
r=struct('valid',false,'complete',false,'coverage_fraction',0, ...
 'status','数据无效','reasons',{{}},'measurement_limited',false, ...
 'start_boundary_detected',false,'end_boundary_detected',false, ...
 'clipping_detected',false,'sample_continuity',false,'evidence',evidence, ...
 'resource_usage',struct('chunk_samples',p.chunk_samples,'statistics_full_record',true, ...
 'boundary_envelope_sampled',false,'boundary_envelope_samples',0));
required={'time_s','voltage_v','sample_rate_hz','source','capture_id'};
if ~isstruct(c) || ~isscalar(c),r.reasons={'采集数据须为标量结构'};return,end
for k=1:numel(required)
 if ~isfield(c,required{k}),r.reasons={['缺少 ' required{k}]};return,end
end
t=c.time_s;y=c.voltage_v;fs=c.sample_rate_hz;
if ~numericVector(t) || ~numericVector(y) || numel(t)<128 || numel(t)~=numel(y) || ...
 ~finiteScalar(fs) || fs<=0 || isempty(c.capture_id)
 r.reasons={'样本、时间轴、采样率或采集编号无效'};return
end
md=field(c,'metadata',struct());if ~isstruct(md) || ~isscalar(md),md=struct();end
limitsKnown=finiteScalar(field(md,'adc_min_v',[])) && finiteScalar(field(md,'adc_max_v',[])) && md.adc_max_v>md.adc_min_v;
N=numel(y);low=Inf;highValue=-Inf;maxTime=0;maxStepError=0;minStep=Inf;clippedCount=0;
for first=1:p.chunk_samples:N
 last=min(N,first+p.chunk_samples-1);
 tx=double(t(max(1,first-1):last));z=double(y(first:last));
 if any(~isfinite(tx)) || any(~isfinite(z)),r.reasons={'样本或时间轴存在非有限数值'};return,end
 dt=diff(tx);minStep=min(minStep,min(dt));maxStepError=max(maxStepError,max(abs(dt-1/fs)));
 maxTime=max(maxTime,max(abs(tx)));low=min(low,min(z));highValue=max(highValue,max(z));
 if limitsKnown,clippedCount=clippedCount+sum(z<=md.adc_min_v | z>=md.adc_max_v);end
end
r.sample_continuity=minStep>0 && maxStepError<=max(1e-5/fs,eps(maxTime)*16);
if ~r.sample_continuity,r.reasons={'原始时间轴不连续或与实际采样率不一致'};return,end
peak=max(abs([low highValue]));
if highValue-low<=eps(max(1,peak)),r.reasons={'全零或恒定记录，无法识别 RF'};return,end
r.valid=true;r.record_range_s=[double(t(1)) double(t(end))+1/fs];r.sample_count=N;
if scalarFlag(cfg,'measurement_reference_verified')==1
 r.evidence.reference_model='pass';
elseif scalarFlag(cfg,'measurement_reference_verified')==0
 r.measurement_limited=true;
 r.reasons{end+1}=field(cfg,'measurement_reference_note','当前配置参考模型尚未验证');
end
if scalarFlag(cfg,'reference_model_mismatch')==1,r.evidence.reference_model='fail';r.measurement_limited=true;end
if scalarFlag(c,'completion_verified')==1,r.evidence.capture_completion='pass';end
if scalarFlag(md,'physical_connection_verified')==1,r.evidence.physical_connection='pass';end
if scalarFlag(md,'calibration_verified')==1,r.evidence.calibration='pass';end
if scalarFlag(md,'calibration_failed')==1,r.evidence.calibration='fail';r.measurement_limited=true;r.reasons{end+1}='校准状态明确失败';end
clipped=scalarFlag(md,'clipped');
if clipped>=0,r.evidence.clipping='pass';r.clipping_detected=clipped==1;end
if limitsKnown
 r.evidence.clipping='pass';r.clipping_detected=r.clipping_detected || clippedCount/N>.001;
 r.clipped_sample_fraction=clippedCount/N;
end
if r.clipping_detected
 r.evidence.clipping='fail';r.measurement_limited=true;r.reasons{end+1}='存在削顶，幅度和频率质量结果受限';
elseif strcmp(r.evidence.clipping,'unknown')
 r.measurement_limited=true;r.reasons{end+1}='未提供有效削顶标志或ADC电压边界，削顶状态未知';
end
freq=[field(cfg,'f0_hz',0),field(cfg,'f1_hz',0)];
mode=upper(string(field(cfg,'mode','')));
if ~isscalar(mode) || ~ismember(mode,["CW","LFM","NLFM","HOP"]),r.valid=false;r.reasons{end+1}='分析类型无效';return,end
if mode=="HOP",freq=[freq reshape(field(cfg,'frequencies_hz',[]),1,[])];end
if ~isnumeric(freq) || ~isreal(freq) || any(~isfinite(freq(:)))
 r.valid=false;r.reasons{end+1}='分析参考频率无效';return
end
high=max(abs(freq));
if high>=fs/2,r.measurement_limited=true;r.reasons{end+1}='目标频率达到或超过 Nyquist 范围';end
bandwidth=field(md,'analog_bandwidth_hz',[]);
if finiteScalar(bandwidth) && bandwidth>0
 if high>bandwidth
  r.evidence.analog_bandwidth='fail';r.measurement_limited=true;r.reasons{end+1}='目标频率超过示波器声明的模拟带宽';
 elseif scalarFlag(md,'bandwidth_verified')==1
  r.evidence.analog_bandwidth='pass';
 else
  r.measurement_limited=true;r.reasons{end+1}='已有模拟带宽声明，实际通道带宽/滤波形状尚未验证';
 end
else
 r.measurement_limited=true;r.reasons{end+1}='未提供有效实际通道模拟带宽，测量能力未验证';
end
passband=field(md,'analog_passband_hz',[]);
if isnumeric(passband) && isreal(passband) && isvector(passband) && numel(passband)==2 && ...
 all(isfinite(passband)) && passband(1)>=0 && passband(2)>passband(1)
 referenceFrequencies=freq;
 if mode=="CW",referenceFrequencies=field(cfg,'f0_hz',0);end
 if mode=="HOP" && ~isempty(field(cfg,'frequencies_hz',[]))
  referenceFrequencies=cfg.frequencies_hz;
 end
 lowestFrequency=min(abs(referenceFrequencies(:)));
 if ismember(mode,["LFM","NLFM"]) && min(referenceFrequencies(:))<=0 && max(referenceFrequencies(:))>=0
  lowestFrequency=0;
 end
 if lowestFrequency<passband(1)
  r.evidence.analog_bandwidth='fail';r.measurement_limited=true;
  r.reasons{end+1}='目标频率低于示波器记录的通带下限';
 end
end
start=field(cfg,'pulse_start_s',0);
if ~finiteScalar(start),r.valid=false;r.reasons{end+1}='脉冲起点无效';return,end
if mode=="CW"
 r.coverage_fraction=1;r.complete=true;
 if high>0 && (double(t(end))-double(t(1)))*high<20,r.measurement_limited=true;r.reasons{end+1}='稳态记录不足20个目标周期';end
elseif mode=="HOP"
 triggers=field(cfg,'hop_trigger_times_s',[]);
 if numericVector(triggers) && numel(triggers)==257 && all(isfinite(triggers)) && all(diff(triggers)>0)
  r.coverage_fraction=max(0,min(double(t(end))+1/fs,triggers(end))-max(double(t(1)),triggers(1)))/(triggers(end)-triggers(1));
  r.complete=double(t(1))<=triggers(1)+1e-5/fs && double(t(end))+1/fs>=triggers(end)-1e-5/fs;
 else
  r.reasons{end+1}='缺少256跳对应的257个实测输入触发/驻留边界，不能证明完整顺序与驻留时间';
  r.measurement_limited=true;
 end
else
 T=field(cfg,'pulse_s',NaN);
 if ~finiteScalar(T) || T<=0 || ~isfinite(start+T),r.valid=false;r.reasons{end+1}='脉宽无效';return,end
 finish=start+T;r.expected_range_s=[start finish];
 r.coverage_fraction=min(1,max(0,min(double(t(end))+1/fs,finish)-max(double(t(1)),start))/T);
 width=max(8,min(2048,round(fs*T/200)));
 ranges=[start finish;start-.1*T start;finish finish+.1*T];
 indices=cell(1,3);counts=zeros(1,3);
 for k=1:3
  [a,b]=radarlab.sampleRange(t,ranges(k,1),ranges(k,2));counts(k)=max(0,b-a+1);
  if counts(k)>0,indices{k}=unique(round(linspace(a,b,min(counts(k),p.max_boundary_envelope_samples))))';else,indices{k}=zeros(0,1);end
 end
 if counts(1)==0,r.status='仅局部数据';r.reasons{end+1}='记录未覆盖目标脉冲';return,end
 allIndices=unique(vertcat(indices{:}));env=envelopeAt(y,allIndices,width,p.chunk_samples,peak);
 values=cell(1,3);
 for k=1:3,[~,positions]=ismember(indices{k},allIndices);values{k}=env(positions);end
 ref=median(values{1});on=values{1}>ref*.4;insideTimes=double(t(indices{1}));insideTimes=insideTimes(:);
 r.start_boundary_detected=counts(2)>=width && any(on & insideTimes<start+.1*T) && median(values{2})<ref*.2;
 r.end_boundary_detected=counts(3)>=width && any(on & insideTimes>finish-.1*T) && median(values{3})<ref*.2;
 r.resource_usage.boundary_envelope_sampled=any(counts>p.max_boundary_envelope_samples);
 r.resource_usage.boundary_envelope_samples=numel(allIndices);
 r.resource_usage.boundary_envelope_method='same moving RMS; at most budgeted uniformly spaced samples per inside/pre/post region';
 r.pulse_boundary_method='wideband_rms';
 if r.coverage_fraction>=1-1e-10 && ~(r.start_boundary_detected && r.end_boundary_detected) && ...
    ~r.measurement_limited && strcmp(r.evidence.reference_model,'pass') && ...
    radarlab.pairedPulseBoundaries(c,cfg,start,T,p)
  r.start_boundary_detected=true;r.end_boundary_detected=true;
  r.pulse_boundary_method='paired_trigger_and_in_band_power';
 end
 r.complete=r.coverage_fraction>=1-1e-10 && r.start_boundary_detected && r.end_boundary_detected;
 if ~r.complete,r.reasons{end+1}='未同时确认完整时间窗口及脉冲起止边界，仅允许局部分析';end
end
if r.complete,r.status='已计算，未设置验收门限';else,r.status='仅局部数据';end
if r.measurement_limited,r.status='测量条件受限';end
end

function env=envelopeAt(y,indices,width,chunk,scale)
env=zeros(numel(indices),1);N=numel(y);group=floor((indices-1)/chunk);
groups=unique(group)';
for number=groups
 positions=find(group==number);first=number*chunk+1;last=min(N,first+chunk-1);
 left=max(1,first-width);right=min(N,last+width);
 block=double(y(left:right));block=block(:)/scale;
 rms=sqrt(movmean(block.^2,width))*scale;
 env(positions)=rms(indices(positions)-left+1);
end
end
function yes=numericVector(v),yes=isnumeric(v) && isreal(v) && isvector(v);end
function yes=finiteScalar(v),yes=isnumeric(v) && isreal(v) && isscalar(v) && isfinite(v);end
function v=field(s,n,d),if isstruct(s) && isscalar(s) && isfield(s,n),v=s.(n);else,v=d;end,end
function v=scalarFlag(s,name)
v=-1;q=field(s,name,[]);
if (isnumeric(q) || islogical(q)) && isreal(q) && isscalar(q) && isfinite(q) && ismember(q,[0 1]),v=double(q);end
end
