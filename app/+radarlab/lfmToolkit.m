function a=lfmToolkit(t,y,fs,cfg)
% Bounded implementation of the LSY v2 peak method; original reference source archived in the maintenance package.
assert(exist('kaiser','file'),'Radar:LSYDependency','LSY STFT线性度需要 Signal Processing Toolbox (kaiser)。');
policy=radarlab.analysisPolicy(cfg);
assert(isnumeric(t) && isreal(t) && isvector(t) && isnumeric(y) && isreal(y) && isvector(y) && numel(t)==numel(y), ...
 'Radar:LSYSamples','时间轴与实数采样向量必须等长');
t=t(:);y=y(:);B=cfg.f1_hz-cfg.f0_hz;T=cfg.pulse_s;start=cfg.pulse_start_s;k=B/T;
assert(B~=0 && T>0,'Radar:LSYBandwidth','LFM带宽和脉宽必须非零');
bounds=[start start+T];if isfield(cfg,'lfm_analysis_windows_s'),bounds=cfg.lfm_analysis_windows_s;end
assert(isnumeric(bounds) && isreal(bounds) && size(bounds,2)==2 && size(bounds,1)>=1 && size(bounds,1)<=32 && all(isfinite(bounds(:))) && all(bounds(:,2)>bounds(:,1)), ...
 'Radar:LSYWindow','LFM分析窗口须为1～32个递增的有限时间范围');
a=struct('segments',{{}},'time_s',[],'frequency_hz',[],'fit_hz',[],'ideal_hz',[],'fit_residual_hz',[], ...
 'resource_usage',struct('policy',policy,'frame_subsampled',false,'processed_frames',0,'segments',{{}}));
for j=1:size(bounds,1)
 [first,last]=radarlab.sampleRange(t,bounds(j,1),bounds(j,2));
 extracted=radarlab.lfmTrack(y,first,last,fs,policy);
 removedDC=extracted.removed_dc_v;N=extracted.window_samples;nfft=extracted.nfft;
 tau=diff(bounds(j,:));bw=k*tau;tt=extracted.time_s;times=tt+double(t(first));track=extracted.frequency_hz;
 ideal=cfg.f0_hz+k*(times-start);ei=track-ideal;
 p=polyfit(times-bounds(j,1),track,1);fit=polyval(p,times-bounds(j,1));e=track-fit;lin=max(abs(e))/abs(bw);
 a.resource_usage.segments{j}=extracted.resource_usage;
 a.resource_usage.frame_subsampled=a.resource_usage.frame_subsampled || extracted.resource_usage.frame_subsampled;
 a.resource_usage.processed_frames=a.resource_usage.processed_frames+extracted.resource_usage.processed_frames;
 residual=e;den=sum((track-mean(track)).^2);r2=1-sum(residual.^2)/max(den,eps);
 m=struct('linearity_max_over_bandwidth',lin,'linearity_percent',100*lin,'linearity_rms_hz',sqrt(mean(e.^2)),'linearity_max_hz',max(abs(e)), ...
  'linearity_normalized_rms',sqrt(mean(e.^2))/abs(bw),'fitted_slope_hz_per_s',p(1),'ideal_slope_hz_per_s',k,'slope_relative_error',(p(1)-k)/abs(k), ...
  'fitted_start_hz',p(2),'fitted_end_hz',polyval(p,tau),'fitted_bandwidth_hz',p(1)*tau,'fitted_R2',r2, ...
  'ideal_rms_error_hz',sqrt(mean(ei.^2)),'ideal_max_error_hz',max(abs(ei)),'effective_fit_time_range_s',[times(1) times(end)]);
 reliable=all(isfinite(track)) && all(abs(track-ideal)<max(.1*abs(bw),4*fs/N));
 if isfield(cfg,'analysis_fit_only') && cfg.analysis_fit_only
  measuredBW=abs(p(1)*tau);
  reliable=all(isfinite(track)) && measuredBW>4*fs/N && r2>.8;
  m.linearity_max_over_bandwidth=max(abs(e))/abs(B);
  m.linearity_percent=100*m.linearity_max_over_bandwidth;
  m.linearity_normalized_rms=sqrt(mean(e.^2))/abs(B);
  m.normalization_bandwidth_hz=abs(B);
  m=rmfield(m,{'ideal_slope_hz_per_s','slope_relative_error','ideal_rms_error_hz','ideal_max_error_hz'});
 end
 a.segments{j}=struct('requested_window_s',bounds(j,:),'bandwidth_hz',bw,'removed_dc_v',removedDC,'metrics',m,'track_in_expected_band',reliable, ...
  'window_samples',N,'nfft',nfft,'fft_bin_hz',fs/nfft,'window_resolution_hz',fs/N,'retained_slices',numel(tt));
 fields={'time_s','frequency_hz','fit_hz','ideal_hz','fit_residual_hz'};values={times,track,fit,ideal,e};
 for f=1:numel(fields),a.(fields{f})=[a.(fields{f});values{f}(:);NaN];end
 drawnow limitrate
end
a.parameters=struct('function','radarlab.lfmTrack (bounded LSY v2 spectral-peak method)','reference','fit','definition','max(abs(f_track - polyfit_line)) / abs(segment bandwidth)', ...
 'window','Kaiser beta 6','overlap_samples',0,'edge_fraction',.05,'sampling_rate_hz',fs,'extract',false,'time_alignment_s',0, ...
 'interpolation','parabolic dB peak, original LSY v2 formula','preprocessing','subtract one constant chunk-accumulated mean per segment; no filtering, resampling or time warping','segmentation','known output windows; no fitting across idle gaps','acceptance_thresholds','none');
if isfield(cfg,'analysis_fit_only') && cfg.analysis_fit_only,a.parameters.definition='max(abs(f_track - polyfit_line)) / abs(captured configuration bandwidth); current record fit only';a.parameters.segmentation='explicit measured analysis window; toolkit edge trim; no assumed trigger alignment';end
a.metrics=a.segments{1}.metrics;
if numel(a.segments)>1
 a.metrics=struct('segments',numel(a.segments),'worst_linearity_max_over_bandwidth',max(cellfun(@(s)s.metrics.linearity_max_over_bandwidth,a.segments)), ...
  'worst_linearity_percent',max(cellfun(@(s)s.metrics.linearity_percent,a.segments)),'note','分段拟合；各段带宽归一化，非跨间隔整体拟合');
end
a.parameters.resource_policy=policy;
a.parameters.frame_subsampled=a.resource_usage.frame_subsampled;
a.reliable=all(cellfun(@(s)s.track_in_expected_band,a.segments));
end
