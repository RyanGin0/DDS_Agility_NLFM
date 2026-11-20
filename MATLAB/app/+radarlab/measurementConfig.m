function q=measurementConfig(c,b)
% Bind analysis to its physical reference plane. Chassis offsets are the
% existing dds_rf_config.m convention: lower/upper USB LO = 6.05/8.55 GHz.
cap=radarlab.capabilities();q=c;
if isfield(b,'analysis_config')
 q=b.analysis_config;
 % Instrument-only edits may reuse the compiled waveform reference.
 % Keep its quantized waveform values while using the current scope roles.
 names=fieldnames(c);
 for k=1:numel(names)
  name=names{k};if startsWith(name,'scope_'),q.(name)=c.(name);end
 end
end
q.measurement_reference_verified=true;q.measurement_reference_note='direct DAC';
plane='direct_dac';if isfield(c,'scope_reference_plane'),plane=c.scope_reference_plane;end
q.scope_reference_plane=plane;
if isfield(b,'rf_target') && b.rf_target
 if strcmp(plane,'chassis_rf')
  q.measurement_reference_note='机箱 RF：使用编译后的双 LO 参考';
 elseif strcmp(plane,'direct_dac')
  q=rfTargetDacReference(q,b);
 else
  q.measurement_reference_verified=false;
  q.measurement_reference_note='无法确定 RF 波形的测量位置。';
 end
 return
end
if strcmp(c.mode,'HOP')
 q.frequencies_hz=b.quantized_frequency_hz(:);
 if strcmp(plane,'chassis_rf')
  offsets=cap.rf_lo_hz(1)+diff(cap.rf_lo_hz)*(c.frequencies_hz(:)>=cap.rf_split_hz);
  if ~isfield(b,'hop_frequency_plane'),q.frequencies_hz=q.frequencies_hz+offsets;end
 elseif isfield(b,'actual_dac_frequency_hz')
  q.frequencies_hz=b.actual_dac_frequency_hz(:);
 end
 q.f0_hz=min(q.frequencies_hz);q.f1_hz=max(q.frequencies_hz);
 return
end
q.reference_time_s=b.reference_time_s;q.reference_frequency_hz=b.reference_frequency_hz;
if ~strcmp(plane,'chassis_rf'),return,end
q.measurement_reference_note='Existing chassis USB mapping, LO 6.05/8.55 GHz; mapping is not calibration proof';
advanced=c.compensation_enabled || c.stitch_enabled || (isfield(c,'lfm_custom_channels') && c.lfm_custom_channels);
if advanced
 if isfield(b.cfg,'quality'),map=b.cfg.quality.mapping;target=b.cfg.quality.target;
 elseif isfield(b.cfg,'stitch'),map=b.cfg.stitch.mapping;target=b.cfg.stitch.target;
 else,map=struct;target=struct;end
 valid=isfield(map,'ch') && numel(map.ch)==2 && ...
  all(abs([map.ch.rf_offset_hz]-cap.rf_lo_hz)<1) && ...
  all([map.ch.frequency_sign]==1) && all([map.ch.nyquist_zone]==1);
 if ~valid
  q.measurement_reference_verified=false;
  q.measurement_reference_note='当前补偿/拼接模型不是 LO 6.05/8.55 GHz、双上边带机箱模型；禁止按直连 DAC 参考评价机箱 RF。';return
 end
 q.f0_hz=target.start_hz;q.f1_hz=target.stop_hz;q.pulse_s=target.duration_s;q.pulse_start_s=target.origin_s;
 active=b.cfg.ch([b.cfg.ch.enabled]);windows=sortrows([[active.delay_us]' [active.delay_us]'+[active.width_us]']*1e-6,1);
 if size(windows,1)>1 && windows(2,1)>windows(1,2),q.lfm_analysis_windows_s=windows;
 else,q.lfm_analysis_windows_s=[min(windows(:,1)) max(windows(:,2))];end
 q.reference_time_s=linspace(0,q.pulse_s,4096)';q.reference_frequency_hz=q.f0_hz+(q.f1_hz-q.f0_hz)*q.reference_time_s/q.pulse_s;
else
 % Basic mode in this GUI enables only channel 0, as proven by b.cfg.ch.
 if ~b.cfg.ch(1).enabled || b.cfg.ch(2).enabled || b.cfg.dac.nyquist(1)~=1
  q.measurement_reference_verified=false;q.measurement_reference_note='基本波形不是已定义的下频段单路 Nyquist1 映射';return
 end
 q.f0_hz=q.f0_hz+cap.rf_lo_hz(1);q.f1_hz=q.f1_hz+cap.rf_lo_hz(1);q.reference_frequency_hz=q.reference_frequency_hz+cap.rf_lo_hz(1);
 if strcmp(c.mode,'CW'),q.f1_hz=q.f0_hz;end
 if min([q.f0_hz q.f1_hz])<cap.rf_band_hz(1) || max([q.f0_hz q.f1_hz])>cap.rf_split_hz
  q.measurement_reference_verified=false;q.measurement_reference_note='下频段机箱 RF 目标超出已有工程的 6.5–9 GHz 范围';
 end
end
end

function q=rfTargetDacReference(q,b)
q.measurement_reference_verified=false;
q.measurement_reference_note='直连 DAC：须有唯一启用的 DAC 及其编译频率参考。';
if ~isfield(b,'rf_channels') || ~iscell(b.rf_channels) || numel(b.rf_channels)~=2 || ...
   ~all(cellfun(@(x)isstruct(x) && isscalar(x) && isfield(x,'enabled'),b.rf_channels))
 return
end
active=b.rf_channels(cellfun(@(x)x.enabled,b.rf_channels));
if numel(active)~=1 || ~isfield(b,'quantized_frequency_hz') || ~isfield(b,'reference_time_s')
 return
end
profile=active{1};
required={'channel','lo_hz','start_s','duration_s','dac_start_hz','dac_stop_hz'};
if ~all(isfield(profile,required)),return,end
track=b.quantized_frequency_hz-profile.lo_hz;
time=b.reference_time_s-profile.start_s;
if numel(track)<2 || numel(time)~=numel(track) || any(~isfinite(track(:))) || ...
   any(~isfinite(time(:))) || any(diff(time(:))<=0) || profile.duration_s<=0
 return
end
q.f0_hz=profile.dac_start_hz;q.f1_hz=profile.dac_stop_hz;
q.pulse_start_s=profile.start_s;q.pulse_s=profile.duration_s;
q.reference_time_s=time;q.reference_frequency_hz=track;
q.measurement_reference_verified=true;
q.measurement_reference_note=sprintf('直连 DAC：使用唯一启用的逻辑通道 %d（LO %.3f GHz）',profile.channel,profile.lo_hz/1e9);
end
