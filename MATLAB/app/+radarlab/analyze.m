function r=analyze(c,cfg)
% Pure analysis. Capture identity/source and acquisition-specific reference stay attached.
cfg=radarlab.hopTriggers(c,cfg);
policy=radarlab.analysisPolicy(cfg);
r=struct('status','数据无效','valid',false,'quality_pass',false, ...
 'capture_id',get(c,'capture_id',''),'source',get(c,'source','UNKNOWN'), ...
 'config',cfg,'input_config',cfg,'metrics',struct(),'parameters',struct(),'warnings',{{}});
r.integrity=radarlab.integrity(c,cfg);r.input_integrity=r.integrity;r.status=r.integrity.status;
r.resource_usage=struct('policy',policy,'raw_samples_preserved',true,'integrity',r.integrity.resource_usage);
if ~r.integrity.valid,r.warnings=r.integrity.reasons;return,end
if isfield(cfg,'measurement_reference_verified') && ~cfg.measurement_reference_verified
 r.status='测量条件受限';r.warnings=r.integrity.reasons;
 if ~isfield(c,'acquisition_origin') || ~strcmp(c.acquisition_origin,'existing_scope_record'),return,end
 r.parameters.reference_binding='Current scope record: configured reference not verified';
end
t=c.time_s(:);y=c.voltage_v(:);fs=double(c.sample_rate_hz);
r.warnings=r.integrity.reasons;r.parameters.time_alignment_s=0;
r.parameters.acceptance_thresholds='未设置工程验收门限；计算成功不等于质量通过';
currentRecord=isfield(c,'acquisition_origin') && strcmp(c.acquisition_origin,'existing_scope_record');
r.parameters.display_full_record=currentRecord;
r.parameters.input_sample_count=numel(y);r.parameters.input_time_range_s=[t(1) t(end)];
mode=upper(string(cfg.mode));
if mode=="CW"
 r=cw(r,t,y,fs,cfg,c,policy);return
end
if ~ismember(mode,["LFM","NLFM","HOP"]),error('RadarLab:Mode','不支持的分析类型');end
start=get(cfg,'pulse_start_s',0);
general=mode=="NLFM" && strcmpi(get(cfg,'nlfm_model',''),'general');
seams=start+get(cfg,'reference_crossing_time_s',[]);
sampleFirst=1;sampleLast=numel(y);
if mode~="HOP" && ~currentRecord,[sampleFirst,sampleLast]=radarlab.sampleRange(t,start,start+cfg.pulse_s);end
analysisCount=max(0,sampleLast-sampleFirst+1);
if analysisCount<256,r.status='算法未能可靠提取';r.warnings{end+1}='有效窗口不足256个样本';return,end
% Hann STFT; bounded time/frequency display, no Signal Processing Toolbox required.
N=min(policy.max_stft_window_samples,2^floor(log2(analysisCount/16)));N=max(64,N);
if general && isfield(cfg,'reference_time_s') && numel(cfg.reference_time_s)>1
 slope=max(abs(diff(cfg.reference_frequency_hz(:))./diff(cfg.reference_time_s(:))));
 if slope>0,N=min(N,max(64,2^floor(log2(2*fs/sqrt(slope)))));end
end
if mode=="HOP" && isfield(cfg,'hop_trigger_times_s') && numel(cfg.hop_trigger_times_s)==257
 dwell=min(diff(cfg.hop_trigger_times_s));N=min(N,max(64,2^floor(log2(fs*dwell/4))));
end
nfft=4*N;
hop=max(1,floor(N/4));frameCount=floor((analysisCount-N)/hop)+1;
if frameCount>policy.max_stft_frames
 starts=unique(round(linspace(sampleFirst,sampleLast-N+1,policy.max_stft_frames)));
else
 starts=sampleFirst+(0:frameCount-1)*hop;
end
ordinaryStarts=starts;
if general && ~isempty(seams)
 boundary=round((seams(:).'-t(1))*fs)+1;
 seamStarts=[boundary-N boundary-N/2 boundary];
 seamStarts=seamStarts(seamStarts>=sampleFirst & seamStarts<=sampleLast-N+1);
 starts=unique([starts seamStarts]);
end
r.resource_usage.stft=struct('available_frames',frameCount,'processed_frames',numel(starts), ...
 'frame_subsampled',frameCount>policy.max_stft_frames,'analysis_sample_range',[sampleFirst sampleLast], ...
 'maximum_window_samples',policy.max_stft_window_samples);
w=.5-.5*cos(2*pi*(0:N-1)'/N);freq=(0:nfft/2)'*fs/nfft;
displayBins=unique(round(linspace(1,numel(freq),min(2049,numel(freq)))));
power=zeros(numel(displayBins),numel(starts),'single');track=nan(numel(starts),1);snr=track;times=track;energy=track;
frequencyRange=[cfg.f0_hz cfg.f1_hz];
if mode=="HOP",frequencyRange=[frequencyRange reshape(get(cfg,'frequencies_hz',[]),1,[])];end
lo=min(frequencyRange);hi=max(frequencyRange);
margin=max(4*fs/N,.05*(hi-lo));band=freq>=max(fs/nfft,lo-margin) & freq<=min(fs/2,hi+margin);
if currentRecord,band=freq>0;end
for k=1:numel(starts)
 if mod(k,20)==0,drawnow limitrate;end
 q=double(y(starts(k):starts(k)+N-1));q=q-mean(q);mag=abs(fft(q.*w,nfft));mag=mag(1:numel(freq));
 power(:,k)=single(mag(displayBins));times(k)=t(starts(k))+(N-1)/(2*fs);energy(k)=sqrt(mean(q.^2));
 search=mag;search(~band)=0;[peak,j]=max(search);floorValue=median(mag(2:end));snr(k)=20*log10(max(peak,realmin)/max(floorValue,realmin));
 if j>1 && j<numel(freq) && peak>0
  db=log(max(mag(j-1:j+1),realmin));den=db(1)-2*db(2)+db(3);delta=0;
  if den<0,delta=max(-.5,min(.5,.5*(db(1)-db(3))/den));end
  track(k)=freq(j)+delta*fs/nfft;
 end
end
good=isfinite(track) & snr>=12 & energy>=max(energy)*.15;
% Reject isolated outliers rather than force every STFT column into a trajectory.
if mode~="HOP" && sum(good)>5
 local=movmedian(track,5,'omitnan');good=good & abs(track-local)<max(4*fs/N,.1*abs(cfg.f1_hz-cfg.f0_hz));
end
r.time_s=times;r.frequency_hz=track;r.valid_track=good;r.track_snr_db=snr;
r.stft_frequency_hz=freq(displayBins);r.stft_db=20*log10(max(power,realmin('single'))/max(max(power(:)),realmin('single')));
r.parameters.window='periodic Hann';r.parameters.window_samples=N;r.parameters.nfft=nfft;r.parameters.fft_bin_hz=fs/nfft;
r.parameters.sampling_rate_hz=fs;
r.parameters.window_resolution_hz=fs/N;r.parameters.hop_samples=diff(starts);r.parameters.minimum_peak_to_median_db=12;
r.metrics.valid_trajectory_fraction=mean(good);
if sum(good)<5 || (mean(good)<.5 && ~(currentRecord && ismember(mode,["LFM","NLFM"]))),r.status='算法未能可靠提取';r.warnings{end+1}='频谱峰显著性/能量/连续性不足';return,end
if mode=="HOP",r=hops(r,cfg,good);return,end
explicitOrigin=isfield(cfg,'analysis_origin_explicit') && cfg.analysis_origin_explicit;
if currentRecord && mode=="NLFM" && ~explicitOrigin
 if strcmpi(get(cfg,'nlfm_model',''),'general')
  r.status='缺少通用 NLFM 的脉冲时间基准';
  r.warnings{end+1}='请以独立触发及固定链路延时设置脉冲起点后重新分析。';return
 end
 try
  alignment=radarlab.alignNLFM(times,track,good,cfg);
  start=alignment.origin_s;cfg.pulse_start_s=start;explicitOrigin=true;
  good=good & alignment.selected;r.parameters.automatic_alignment=alignment;
  r.parameters.time_alignment_s=start;
  % Export the reference actually used below; retain the pre-alignment input.
  % Window coverage and its warnings must describe that same effective origin.
  r.config=cfg;r.integrity=radarlab.integrity(c,cfg);r.resource_usage.integrity=r.integrity.resource_usage;
  r.status=r.integrity.status;r.warnings=r.integrity.reasons;
  if ~r.integrity.valid,return,end
  r.warnings{end+1}=sprintf('NLFM自动对齐：实测脉冲起点 %.6f us（原始时间轴）；仅平移参考时间，未改变频率或脉宽。',start*1e6);
 catch err
  r.metrics=struct();r.status='算法未能可靠提取';r.warnings{end+1}=err.message;return
 end
end
if currentRecord && mode=="LFM" && ~explicitOrigin
 % Existing scope records have no verified trigger/configuration time binding.
 % Show the entire measured record, never an arbitrary t>=0 slice or ideal track.
 r.parameters.reference_binding='Unbound current scope record; full measured time axis; no ideal overlay';
 r.parameters.display_full_record=true;
 try
   % Select one contiguous measured burst. Never join pulses across idle gaps.
   active=good & energy>=max(energy)*.5;
   transitions=diff([false;active(:);false]);
   firstFrame=find(transitions==1);lastFrame=find(transitions==-1)-1;
   assert(~isempty(firstFrame),'Radar:LFMWindow','没有连续有效LFM时频轨迹');
   [~,chosen]=max(lastFrame-firstFrame+1);
   a=firstFrame(chosen);b=lastFrame(chosen);
   assert(b-a+1>=5,'Radar:LFMWindow','连续有效LFM轨迹不足5帧');
   window=[times(a)+N/(2*fs) times(b)-N/(2*fs)];
   assert(diff(window)*fs>=256,'Radar:LFMWindow','连续有效LFM窗口不足256个样本');
   fitCfg=cfg;fitCfg.pulse_start_s=window(1);
   fitCfg.lfm_analysis_windows_s=window;fitCfg.analysis_fit_only=true;
   r.parameters.automatic_window=struct('method','longest contiguous significant STFT run', ...
    'time_range_s',window,'candidate_runs',numel(firstFrame),'selected_frames',b-a+1, ...
    'frame_energy_fraction',.5,'complete_pulse_verified',false);
   lsy=radarlab.lfmToolkit(t,y,fs,fitCfg);
   r.stft_time_s=r.time_s;r.parameters.lfm_linearity=lsy.parameters;r.resource_usage.lfm=lsy.resource_usage;
   if lsy.resource_usage.frame_subsampled,r.status='测量条件受限';r.warnings{end+1}='LFM轨迹按资源预算均匀选择STFT帧；指标仅描述所选帧，原始记录保留。';end
   r.time_s=lsy.time_s;r.frequency_hz=lsy.frequency_hz;r.fit_hz=lsy.fit_hz;
   r.valid_track=isfinite(r.frequency_hz);r.metrics=lsy.metrics;r.lfm_segments=lsy.segments;
   if ~lsy.reliable
    r.metrics=struct();r.status='算法未能可靠提取';r.warnings{end+1}='当前记录未提取到可靠LFM轨迹；显示实测时频图及频谱，不显示无效线性度';return
   end
   expectedSlope=(cfg.f1_hz-cfg.f0_hz)/cfg.pulse_s;
   band=sort([cfg.f0_hz cfg.f1_hz]);margin=max(.05*diff(band),4*fs/N);
   outside=mean(r.frequency_hz(r.valid_track)<band(1)-margin | r.frequency_hz(r.valid_track)>band(2)+margin);
   slopeMismatch=abs(lsy.metrics.fitted_slope_hz_per_s-expectedSlope)*cfg.pulse_s>max(.1*diff(band),8*fs/N);
   if slopeMismatch || outside>.1
    r.parameters.reference_mismatch=true;r.parameters.measured_fit=lsy.metrics;
    r.metrics=struct();r.valid=true;r.status='实测记录与配置不一致';
    r.warnings{end+1}=sprintf('示波器当前记录与配置不一致：实测扫频斜率 %.6g GHz/ms，配置 %.6g GHz/ms；请在示波器重新采集后下载。STFT显示原始实测频率，不按输入频段改写。',lsy.metrics.fitted_slope_hz_per_s/1e12,expectedSlope/1e12);
    return
   end
   r.valid=true;r.status='仅局部数据';
   r.warnings{end+1}='已自动选择单个连续有效LFM区间，线性度为局部实测轨迹拟合；未证明完整脉冲或与当前配置对应';
  catch err
   r.metrics=struct();r.status='算法未能可靠提取';r.warnings{end+1}=err.message;
  end
 return
end
if currentRecord
 good=good & times>=start & times<start+cfg.pulse_s;
 r.parameters.reference_binding='Aligned current record reference; not hardware verified';
 r.parameters.time_alignment_s=start;
end
rel=times-start;B=cfg.f1_hz-cfg.f0_hz;T=cfg.pulse_s;
if mode=="LFM"
 ideal=cfg.f0_hz+B*rel/T;
elseif isfield(cfg,'reference_time_s') && isfield(cfg,'reference_frequency_hz')
 ideal=interp1(cfg.reference_time_s(:),cfg.reference_frequency_hz(:),rel,'linear',NaN);
elseif strcmpi(get(cfg,'nlfm_model',''),'quadratic')
 ideal=cfg.f0_hz+B*(rel/T).^2;
else
 r.status='测量条件受限';r.warnings{end+1}='缺少本次编译对应的 NLFM 参考曲线或明确二次模型';return
end
good=good & isfinite(ideal);r.valid_track=good;r.ideal_hz=ideal;r.error_hz=track-ideal;
if sum(good)<5,r.status='算法未能可靠提取';return,end
e=r.error_hz(good);r.metrics.ideal_rms_error_hz=sqrt(mean(e.^2));r.metrics.ideal_max_error_hz=max(abs(e));
r.metrics.normalized_rms_error=r.metrics.ideal_rms_error_hz/max(abs(B),eps);
r.metrics.effective_fit_time_range_s=[min(times(good)) max(times(good))];
r.metrics.ideal_R2=rsquared(track(good),ideal(good));
if general
 r.parameters.acceptance_thresholds='整脉冲频率 R² ≥ 0.999999';
 inside=times>=start & times<start+T;
 frameStep=max(diff(ordinaryStarts))/fs;
 if isempty(frameStep),frameStep=Inf;end
 complete=r.integrity.complete && all(good(inside)) && min(times(good))-start<=N/(2*fs)+frameStep && ...
     start+T-max(times(good))<=N/(2*fs)+frameStep;
 validTimes=times(good & inside);
 limit=N/(2*fs)+2/fs;
 seamSeen=arrayfun(@(x)any(validTimes>=x-limit & validTimes<x) && any(validTimes>=x & validTimes<=x+limit),seams);
 r.metrics.covered_crossings=nnz(seamSeen);
 r.metrics.expected_crossings=numel(seams);
 r.metrics.trajectory_coverage_fraction=nnz(good & inside)/max(nnz(inside),1);
 intervals=diff([start;seams(:);start+T]);
 gridCoversTrace=frameStep<=min(intervals)/4;
 seamEvidence=isempty(seams) || get(get(c,'metadata',struct()),'nlfm_seam_calibration_verified',false);
 r.metrics.seam_calibration_verified=seamEvidence;
 qualified=complete && ~r.integrity.measurement_limited && seamEvidence && ...
     explicitOrigin && all(seamSeen) && gridCoversTrace && get(cfg,'measurement_reference_verified',false);
 r.quality_pass=qualified && r.metrics.ideal_R2>=0.999999;
 r.metrics.general_nlfm_r2_met=r.quality_pass;
 if r.quality_pass,r.status='整脉冲 NLFM 达到门限';
 elseif qualified,r.status='整脉冲 NLFM 低于门限';
 elseif ~complete || ~all(seamSeen),r.status='轨迹不完整';
 else,r.status='已计算，等待测量证据';end
 if ~seamEvidence
  r.warnings{end+1}='跨界测频已计算。实测验收还需记录独立的两路相位及时延校准。';
 end
 if ~explicitOrigin || ~gridCoversTrace
  r.warnings{end+1}='该评分供诊断。验收需要独立脉冲起点和覆盖各频段的测频帧。';
 end
end
if mode=="LFM"
 try
  cfg.pulse_start_s=start;lsy=radarlab.lfmToolkit(t,y,fs,cfg);
  r.stft_time_s=r.time_s;r.parameters.display_stft=r.parameters;
  r.parameters.lfm_linearity=lsy.parameters;r.resource_usage.lfm=lsy.resource_usage;
  if lsy.resource_usage.frame_subsampled
   r.status='测量条件受限';r.warnings{end+1}='LFM轨迹按资源预算均匀选择STFT帧；指标仅描述所选帧，原始记录保留。';
  end
  r.lfm_segments=lsy.segments;r.metrics=lsy.metrics;
  for name={'time_s','frequency_hz','fit_hz','ideal_hz','fit_residual_hz'},r.(name{1})=lsy.(name{1});end
  r.valid_track=isfinite(r.frequency_hz);r.error_hz=r.frequency_hz-r.ideal_hz;
  if ~lsy.reliable,r.metrics=struct();r.status='算法未能可靠提取';r.warnings{end+1}='LSY STFT全频峰轨迹偏离预期频带；不作为有效线性度';return,end
 catch err
  r.metrics=struct();r.status='算法未能可靠提取';r.warnings{end+1}=['LSY STFT线性度未完成：' err.message];return
 end
end
r.valid=true;
end
function r=cw(r,t,y,fs,cfg,c,policy)
% Analyze the captured pulse's fixed interior; do not count pulse edges as spurs.
requested=[t(1) t(end)+1/fs];
if isfield(cfg,'cw_steady_window_s')
 requested=cfg.cw_steady_window_s;
elseif isfield(cfg,'pulse_s') && isfinite(cfg.pulse_s) && cfg.pulse_s>0
 requested=get(cfg,'pulse_start_s',0)+[.05 .95]*cfg.pulse_s;
end
assert(numel(requested)==2 && all(isfinite(requested)) && requested(2)>requested(1), ...
 'RadarLab:CWWindow','CW 稳态分析窗口无效');
covered=t(1)<=requested(1)+1e-5/fs && t(end)+1/fs>=requested(2)-1e-5/fs;
[first,last]=radarlab.sampleRange(t,requested(1),requested(2));available=max(0,last-first+1);
resourceLimited=available>policy.max_fft_samples;
if resourceLimited
 first=first+floor((available-policy.max_fft_samples)/2);last=first+policy.max_fft_samples-1;
 r.status='测量条件受限';
 r.warnings{end+1}=sprintf('CW稳态窗口含%d点，按资源预算使用中心连续%d点；原始采样完整保留，SFDR仅适用于该子窗口。',available,policy.max_fft_samples);
end
r.resource_usage.cw=struct('available_samples',available,'analyzed_samples',max(0,last-first+1), ...
 'limited',resourceLimited,'selected_sample_range',[first last],'selection','center contiguous window; no resampling');
t=double(t(first:last));y=double(y(first:last));
if numel(y)<128 || (cfg.f0_hz>0 && numel(y)/fs*cfg.f0_hz<20)
 r.status='测量条件受限';r.warnings{end+1}='本次数据不足以覆盖至少128点且20周期的 CW 稳态窗口';return
end
if ~covered
 r.status='测量条件受限';r.warnings{end+1}='CW 稳态窗口仅被部分覆盖，结果限于已捕获交集';
end
% Periodic Hann, power sum in guard bands; harmonics included.
N=numel(y);w=.5-.5*cos(2*pi*(0:N-1)'/N);y=y-mean(y);z=fft(y.*w);p=abs(z(1:floor(N/2)+1)).^2;
f=(0:numel(p)-1)'*fs/N;df=fs/N;guard=4;
requestedBand=get(cfg,'analysis_band_hz',[df fs/2]);band=requestedBand;
md=get(c,'metadata',struct());bandwidth=get(md,'analog_bandwidth_hz',fs/2);
if ~isnumeric(bandwidth) || ~isscalar(bandwidth) || ~isreal(bandwidth) || ~isfinite(bandwidth) || bandwidth<=0,bandwidth=fs/2;end
assert(isnumeric(band) && isreal(band) && numel(band)==2 && all(isfinite(band)) && band(2)>band(1), ...
 'RadarLab:CWBand','CW分析频带须为递增的有限频率范围');
band=reshape(band,1,2);
band=[max(df,band(1)) min([band(2),fs/2,bandwidth])];
if band(2)<requestedBand(2),r.warnings{end+1}='SFDR 仅在示波器声明带宽内计算；保留带外频谱用于诊断，不据此归因 FPGA 杂散。';end
eligible=f>=band(1) & f<=band(2);
if ~any(eligible),r.status='数据无效';r.warnings{end+1}='分析频带不与 FFT 相交';return,end
carrierTolerance=max(10*df,.001*abs(cfg.f0_hz));
carrierBand=eligible & abs(f-cfg.f0_hz)<=carrierTolerance;
if ~any(carrierBand),r.status='测量条件受限';r.warnings{end+1}='目标载频不在有效分析频带内';return,end
v=p;v(~carrierBand)=0;[pk,j]=max(v);carrier=sum(p(max(2,j-guard):min(numel(p),j+guard)));
if pk<=0 || carrier<=0,r.status='算法未能可靠提取';return,end
spurEligible=eligible & abs((1:numel(p))'-j)>2*guard & (1:numel(p))'>guard;
v=p;v(~spurEligible)=0;[sp,k]=max(v);spur=NaN;spurHz=NaN;
if any(spurEligible) && sp>0,indices=max(2,k-guard):min(numel(p),k+guard);indices=indices(spurEligible(indices));spur=sum(p(indices));spurHz=f(k);end
delta=0;if j>1 && j<numel(p),q=log(max(p(j-1:j+1),realmin));den=q(1)-2*q(2)+q(3);if den<0,delta=max(-.5,min(.5,.5*(q(1)-q(3))/den));end,end
carrierHz=f(j)+delta*df;noise=median(p(spurEligible));
r.spectrum_frequency_hz=f;r.spectrum_db=10*log10(max(p,realmin)/carrier);
localNoise=median(p(carrierBand & abs((1:numel(p))'-j)>2*guard));
prominence=10*log10(pk/max(localNoise,realmin));
if ~isfinite(prominence) || prominence<12
 r.status='算法未能可靠提取';r.valid=false;
 r.parameters=struct('sampling_rate_hz',fs,'fft_length',N,'window','periodic Hann','analysis_band_hz',band, ...
  'requested_time_window_s',requested,'carrier_peak_to_local_median_db',prominence,'minimum_carrier_prominence_db',12,'carrier_search_tolerance_hz',carrierTolerance);
 r.warnings{end+1}='指定稳态窗口内没有可靠 CW 载频；请检查触发边沿、电平和原始波形，不能将噪声峰当载频计算 SFDR。';
 return
end
r.metrics=struct('carrier_frequency_hz',carrierHz,'frequency_error_hz',carrierHz-cfg.f0_hz, ...
 'largest_spur_hz',spurHz,'largest_spur_dbc',10*log10(spur/carrier),'sfdr_db',10*log10(carrier/spur), ...
 'median_noise_bin_dbc',10*log10(noise/carrier),'record_duration_s',t(end)-t(1)+1/fs);
r.parameters=struct('sampling_rate_hz',fs,'fft_length',N,'window','periodic Hann','analysis_band_hz',band, ...
 'requested_analysis_band_hz',requestedBand,'declared_analog_bandwidth_hz',bandwidth, ...
 'carrier_search_tolerance_hz',carrierTolerance,'carrier_peak_to_local_median_db',prominence,'minimum_carrier_prominence_db',12, ...
 'requested_time_window_s',requested,'actual_time_window_s',[t(1) t(end)+1/fs], ...
 'steady_window_fully_covered',covered,'steady_window_fully_analyzed',covered && ~resourceLimited, ...
 'analysis_window_limited_by_budget',resourceLimited,'steady_window_method','fixed 5%-95% of captured-config pulse unless explicitly specified; no time alignment', ...
 'fft_bin_hz',df,'mainlobe_excluded_bins_each_side',2*guard,'integration_bins_each_side',guard, ...
 'harmonics','included as spurs when inside analysis band','dc','mean removed and first 4 bins excluded', ...
 'noise','median eligible FFT bin; not a calibrated noise density','units','dBc power ratios; no calibrated dBm', ...
 'acceptance_thresholds','none; numerical result does not imply PASS');
r.valid=true;
end
function r=hops(r,cfg,good)
freqs=get(cfg,'frequencies_hz',[]);times=get(cfg,'hop_trigger_times_s',[]);
if numel(freqs)~=256,r.status='数据无效';r.warnings{end+1}='本次参考表不是256个驻留条目';return,end
r.ideal_sequence_hz=freqs(:);r.metrics.expected_entries=256;
if isfield(cfg,'hop_trigger_evidence') && isfield(cfg.hop_trigger_evidence,'edges_limited') && cfg.hop_trigger_evidence.edges_limited
 monitor=get(cfg,'scope_monitor_channel',2);
 r.status='测量条件受限';r.warnings{end+1}=sprintf('CH%d触发边沿记录达到资源预算；仅对保留的触发区间计算，原始CH%d采样完整保留。',monitor,monitor);
end
if numel(times)~=257 || any(diff(times)<=0)
 r.valid=true;r.status='测量条件受限';r.metrics.sequence_coverage_fraction=0;
 r.warnings{end+1}='仅提供时频诊断：外部输入触发时刻未知，不能以配置驻留时间代替实测驻留时间';return
end
actual=nan(256,1);counts=zeros(256,1);
for j=1:256
 mask=good & r.time_s>=times(j) & r.time_s<times(j+1);counts(j)=sum(mask);
 if counts(j)>=2,actual(j)=median(r.frequency_hz(mask));end
end
valid=isfinite(actual);r.measured_sequence_hz=actual;r.sequence_error_hz=actual-freqs(:);r.dwell_s=diff(times(:));
r.metrics.detected_entries=sum(valid);r.metrics.sequence_coverage_fraction=mean(valid);r.metrics.frequency_rms_error_hz=sqrt(mean(r.sequence_error_hz(valid).^2));
r.metrics.frequency_max_error_hz=max(abs(r.sequence_error_hz(valid)),[],'omitnan');
r.metrics.frequency_error_tolerance_hz=r.parameters.window_resolution_hz;
r.metrics.entries_within_resolution=sum(valid & abs(r.sequence_error_hz)<=r.parameters.window_resolution_hz);
r.metrics.order_consistent_at_resolution=all(valid) && r.metrics.entries_within_resolution==256;
if isfield(cfg,'dwell_s')
 r.parameters.dwell_reference='configured external trigger period';
 if isfield(cfg,'hop_trigger_evidence') && isfield(cfg.hop_trigger_evidence,'period_source')
  r.parameters.dwell_reference='median measured monitor interval; errors describe timing variation';
 end
 r.metrics.dwell_rms_error_s=sqrt(mean((r.dwell_s-cfg.dwell_s).^2));
 r.metrics.dwell_max_error_s=max(abs(r.dwell_s-cfg.dwell_s));
end
r.parameters.hop_alignment='257 measured input-trigger boundaries; repeated adjacent frequencies need trigger evidence';
r.parameters.trigger_timing_resolution_s=1/r.parameters.sampling_rate_hz;
if isfield(cfg,'hop_all_trigger_times_s') && isfield(cfg,'hop_mode') && strcmp(get(cfg,'scope_reference_plane',''),'chassis_rf')
 boundaries=cfg.hop_all_trigger_times_s;count=numel(boundaries)-1;
 codes=radarlab.hopForecast(cfg.hop_mode,cfg.seed,cfg.codes,count,numel(cfg.hop_table_hz));checked=0;matched=0;
 for j=257:count
  mask=good & r.time_s>=boundaries(j) & r.time_s<boundaries(j+1);
  if sum(mask)>=2
   checked=checked+1;value=median(r.frequency_hz(mask));matched=matched+(abs(value-cfg.hop_table_hz(codes(j)))<=r.parameters.window_resolution_hz);
  end
 end
 r.metrics.additional_intervals_checked=checked;r.metrics.additional_intervals_matching=matched;
 r.metrics.continuation_matches_mode=checked>0 && matched==checked;
 r.parameters.continuation_rule='sequence wraps its declared codes; random continues the FPGA PRNG, not a repeated first-256 table';
end
r.valid=true;if sum(valid)<256,r.status='仅局部数据';else,r.status=r.integrity.status;end
end
function v=get(s,n,d)
if isstruct(s) && isscalar(s) && isfield(s,n),v=s.(n);else,v=d;end
end
function r=rsquared(y,p)
den=sum((y-mean(y)).^2);r=NaN;if den>eps(max(1,sum(y.^2))),r=1-sum((y-p).^2)/den;end
end
