function b=compile(c,root)
% Compile using the released compiler; only local resource operations.
paths=radarlab.Paths.get(root);addpath(paths.matlab_source_dir);
c=radarlab.upgradeConfig(c);cap=radarlab.capabilities(root);
assert(ismember(c.mode,{'CW','LFM','NLFM','HOP'}),'RadarLab:Mode','未知波形类型。');
validateattributes(c.amplitude,{'numeric'},{'scalar','real','finite','>=',0,'<=',1});
validateattributes(c.phase_deg,{'numeric'},{'scalar','finite','real'});
validateattributes(c.pulse_s,{'numeric'},{'scalar','real','finite','positive'});
advanced=strcmp(c.mode,'LFM') && (c.lfm_custom_channels || c.compensation_enabled || c.stitch_enabled);
validateattributes(c.pri_s,{'numeric'},{'scalar','real','finite','positive'});
if ~advanced && ~strcmp(c.mode,'HOP'),assert(c.pri_s>=c.pulse_s,'Radar:PRI','重复周期不得小于脉宽');end
if strcmp(c.mode,'NLFM') && strcmp(c.nlfm_model,'general')
 b=radarlab.compileGeneralNLFM(c,root);return
end
if strcmp(c.frequency_input,'RF') && ~strcmp(c.mode,'HOP') && ~advanced
 b=radarlab.compileRF(c,root);return
end
[s,connection]=radarlab.settings(c,root);
s.pri_us=c.pri_s*1e6;s.compensation_enabled=false;s.stitch_enabled=false;
kind=c.mode;if strcmp(kind,'HOP'),kind='CW';end
f1=c.f1_hz;if strcmp(kind,'CW'),f1=c.f0_hz;end
s.channels={kind,c.f0_hz/1e6,f1/1e6,c.pulse_s*1e6,0,c.amplitude,c.phase_deg,0,0,1,true; ...
 kind,c.f0_hz/1e6,f1/1e6,c.pulse_s*1e6,0,c.amplitude,c.phase_deg,0,0,1,false};
if strcmp(kind,'NLFM'),s.experiment='nlfm';assert(strcmp(c.nlfm_model,'quadratic'),'RadarLab:NLFM','固件仅支持二次频率 NLFM。');end
advanced=strcmp(c.mode,'LFM') && (c.lfm_custom_channels || c.compensation_enabled || c.stitch_enabled);
if advanced
 validateattributes(c.compensation_enabled,{'logical'},{'scalar'});validateattributes(c.stitch_enabled,{'logical'},{'scalar'});
 s.compensation_enabled=c.compensation_enabled;s.stitch_enabled=c.stitch_enabled;
 s.stitch_start_mhz=c.stitch_start_mhz;s.stitch_stop_mhz=c.stitch_stop_mhz;
 s.channels=c.compensation_channels;s.quality_file=char(c.quality_file);
 s.quality_reference_enabled=c.lfm_custom_channels && ~isempty(s.quality_file);
 if ~isempty(s.quality_file)
  s.quality_file=radarlab.Paths.model(root,s.quality_file);
 end
end
cfg=waveform_config(s,root);
% Use the same connection configuration as the RF compiler and adapters.
cfg.fpga=connection.fpga;cfg.scope=connection.scope;
assert(ismember(string(c.h_boundary_policy),["strict","hold"]),'Radar:HPolicy','未知H边界策略');
if advanced && cfg.compensation
 cfg.quality.options.amplitude_policy=c.comp_amp_policy;
 cfg.panel_metadata.h_boundary_policy=c.h_boundary_policy;
 for ci=1:2,cfg.quality.models{ci}.metadata.boundary_policy=c.h_boundary_policy;end
 if strcmp(c.h_boundary_policy,'hold')
  cfg.panel_metadata.h_boundary_notice='H边界策略：带外沿用最近边界复数H（端点保持），不阻止编译；延伸区未经实测，不代表补偿质量通过。原H文件不变。';
 end
end
if advanced && min([s.stitch_start_mhz s.stitch_stop_mhz])>=cap.rf_band_hz(1)/1e6
 assert(max([s.stitch_start_mhz s.stitch_stop_mhz])<=cap.rf_band_hz(2)/1e6,'Radar:RFRange','RF目标须在6.5–11.5GHz内');
 assert(isfield(cfg,'quality') && all(abs([cfg.quality.mapping.ch.rf_offset_hz]-cap.rf_lo_hz)<1) && all([cfg.quality.mapping.ch.frequency_sign]==1), ...
 'Radar:RFMapping','补偿H模型须使用当前双本振6.05/8.55GHz上边带映射');
 for ci=1:2
  if cfg.ch(ci).enabled
   ch=cfg.ch(ci);lastHz=ch.stop_MHz-(ch.stop_MHz-ch.start_MHz)/round(ch.width_us*(cap.sample_rate_hz/1e6));
   assert(min([ch.start_MHz lastHz])>=cap.rf_dac_band_hz(1)/1e6-1e-6 && max([ch.start_MHz lastHz])<=cap.rf_dac_band_hz(2)/1e6+1e-6,'Radar:DACBand','目标或重叠窗口超出当前通道DAC 0.45–2.95GHz范围');
   if cfg.compensation
    model=cfg.quality.models{ci};band=model.metadata.valid_band_hz;
    rf=sort([ch.start_MHz lastHz]*1e6+cfg.quality.mapping.ch(ci).rf_offset_hz);
    cfg.panel_metadata.h_coverage(ci)=struct('channel',ci-1,'requested_rf_hz',rf,'measured_band_hz',band,'held_edge_width_hz',[max(0,band(1)-rf(1)),max(0,rf(2)-band(2))]);
    if strcmp(c.h_boundary_policy,'strict')
    assert(rf(1)>=band(1) && rf(2)<=band(2),'Radar:HCoverage', ...
     'RF到DAC映射已完成，但当前H未覆盖通道%d目标RF %.9g–%.9g GHz（H有效范围 %.9g–%.9g GHz）。请使用覆盖该频带的实测H，或缩小目标/保留已标定间隔；不会自动外推。',ci-1,rf(1)/1e9,rf(2)/1e9,band(1)/1e9,band(2)/1e9);
    end
   end
  end
 end
end
% Resolve the delivered identity from a relative manifest, not stale relocation bindings.
cfg.fpga.expected_build_id=cap.expected_build_id32;
b=struct('settings',s,'cfg',cfg,'mode',c.mode,'config',c,'source','OFFLINE_COMPILED');
if strcmp(c.mode,'HOP')
 validateattributes(c.seed,{'numeric'},{'scalar','real','finite','integer','>=',1,'<=',cap.max_seed});
 validateattributes(c.hop_table_hz,{'numeric'},{'vector','nonempty','real','finite','>=',cap.rf_band_hz(1),'<=',cap.rf_band_hz(2)});
 npoints=numel(c.hop_table_hz);assert(npoints>=1 && npoints<=cap.hop_max_points,'RadarLab:Hop','需要1–256个候选频点。');
 assert(c.seed==c.hop_generated_seed && isequal([c.hop_min_hz c.hop_max_hz],c.hop_generated_range_hz(:)'), ...
  'RadarLab:HopStale','种子或范围已改变，请点击重新生成随机序列。');
 if c.hop_custom_table,assert(isequal(c.hop_table_hz(:),c.hop_custom_hz(:)),'Radar:HopStale','自定义频点已修改，请重新生成预览');else,assert(npoints==c.hop_point_count,'Radar:HopStale','频点数已修改，请重新生成预览');end
 if c.hop_custom_table && strcmp(c.hop_mode,'sequence'),radarlab.validateHopIndices(c.codes,npoints);end
 expected=radarlab.hopForecast(c.hop_mode,c.seed,c.codes,cap.hop_preview_count,npoints);
 assert(isequal(c.frequencies_hz(:),reshape(c.hop_table_hz(expected),[],1)),'RadarLab:HopFrozen','模式或码流已修改，请重新生成预期序列。');
 q=struct('rf_GHz',c.hop_table_hz/1e9,'codes',c.codes,'hop_mode',c.hop_mode,'amplitude',c.amplitude, ...
  'random_seed',uint32(c.seed),'phase_deg',repmat(c.phase_deg,1,npoints),'point_gain',ones(1,npoints));
 cfg.cw_sequence=cw_hop_plan(q);b.cfg=cfg;b.hop=cfg;
 r=cw_hop_control('preview',cfg);b.report=r;
 words=[r.begin_command(:);reshape(r.point_commands.',[],1);uint32(r.codes(:)-1)];
 b.packet=typecast(words,'uint8');b.packet_is_transport_frame=false;
 steps=double(r.point_commands(:,4))+double(r.point_commands(:,5))*2^32;
 dac=steps/2^60*cap.sample_rate_hz;channels=double(c.hop_table_hz(:)>=cap.rf_split_hz);rf=dac(:)+cap.rf_lo_hz(1)+diff(cap.rf_lo_hz)*channels;
 b.actual_dac_frequency_hz=dac(expected);b.quantized_frequency_hz=rf(expected);b.hop_frequency_plane='RF';
 b.reference_time_s=(0:255)';b.reference_frequency_hz=b.quantized_frequency_hz;
 b.preview_time_s=[];b.preview_voltage_v=[];
 b.summary=sprintf('%s：%d候选频点；下表为前256次有效外触发的预测。random由FPGA选择且不保证256次后重复；sequence循环码流。',c.hop_mode,npoints);
 b.hop_table=table((1:256)',c.frequencies_hz(:),reshape(rf(expected),[],1),reshape(channels(expected),[],1),reshape(dac(expected),[],1),nan(256,1),nan(256,1), ...
  'VariableNames',{'Index','TargetRF_Hz','ActualRF_Hz','DAC_Channel','ActualDAC_Hz','Dwell_s','Cumulative_s'});
 return
end
if ~advanced
 validateattributes(c.f0_hz,{'numeric'},{'scalar','finite','real','>=',cap.dac_band_hz(1),'<=',cap.dac_band_hz(2)});
 validateattributes(f1,{'numeric'},{'scalar','finite','real','>=',cap.dac_band_hz(1),'<=',cap.dac_band_hz(2)});
 if ~strcmp(c.mode,'CW'),assert(c.f0_hz~=f1,'Radar:Band','扫频起止频率不能相同；单频输出请选择CW。');end
end
[b.packet,b.report]=waveform.compile(cfg);b.packet_is_transport_frame=true;
assert(b.report.sample_rate_hz==cap.sample_rate_hz,'RadarLab:Capabilities','编译器采样率与固件能力描述不一致');
p=b.report.profiles(find([b.report.profiles.enabled],1));ci=p.channel+1;b.preview_dac_channel=p.channel;fs=b.report.sample_rate_hz;
if advanced
 % The selected scope signal is a direct DAC measurement. Never compare it with the combined RF
 % target or assume it proves the stitched output at a different reference plane.
 c.f0_hz=cfg.ch(ci).start_MHz*1e6;f1=cfg.ch(ci).stop_MHz*1e6;
 c.pulse_s=p.sample_count/fs;c.pulse_start_s=p.start_sample/fs;
 b.analysis_config=c;b.analysis_config.f1_hz=f1;
 b.analysis_config.reference_plane=sprintf('Tile1 DAC%d direct CH%d; not combined RF acceptance',p.channel,c.scope_signal_channel);
 if isfield(cfg.panel_metadata,'model_sha256'),b.compensation_model_sha256=cfg.panel_metadata.model_sha256;end
 b.compensation_enabled=cfg.compensation;b.stitch_enabled=s.stitch_enabled;
end
n=unique(round(linspace(0,p.sample_count-1,min(p.sample_count,4096))))';t=n/fs;
f=c.f0_hz+zeros(size(t));
if strcmp(c.mode,'LFM'),f=f+(f1-c.f0_hz)*t/c.pulse_s;end
if strcmp(c.mode,'NLFM'),f=f+(f1-c.f0_hz)*(t/c.pulse_s).^2;end
actual=zeros(size(n));
for k=1:numel(p.segments)
 seg=p.segments(k);idx=n>=seg.start_word*16 & n<(seg.start_word+seg.length_words)*16;
 local=n(idx)-seg.start_word*16;ph=double(seg.phase);
 actual(idx)=(ph(2)+local*ph(3)+local.*(local-1)/2*ph(4))/2^60*fs;
end
b.reference_time_s=t;b.reference_frequency_hz=f;b.quantized_frequency_hz=actual;
% Time preview is a true short DAC-rate slice, not an aliased full-pulse trace.
nt=(0:min(p.sample_count-1,8191))';tt=nt/fs;pp=c.phase_deg/360+c.f0_hz*tt;
if strcmp(c.mode,'LFM'),pp=pp+(f1-c.f0_hz)*tt.^2/(2*c.pulse_s);end
if strcmp(c.mode,'NLFM'),pp=pp+(f1-c.f0_hz)*tt.^3/(3*c.pulse_s^2);end
b.preview_time_s=tt;b.preview_voltage_v=c.amplitude*cos(2*pi*pp);b.preview_amplitude_unit='normalized digital amplitude, not calibrated voltage';
if advanced
 % Reconstruct the actual quantized base polynomial and correction LUT slice.
 phase=zeros(size(nt));gain=zeros(size(nt));
 for k=1:numel(p.segments)
  seg=p.segments(k);idx=nt>=seg.start_word*16 & nt<(seg.start_word+seg.length_words)*16;
  local=nt(idx)-seg.start_word*16;terms=[ones(size(local)),local,local.*(local-1)/2,local.*(local-1).*(local-2)/6];
  phase(idx)=terms*double(seg.phase(:))/2^60;gain(idx)=terms*double(seg.amplitude(:))/2^60;
 end
 if cfg.compensation
  lut=b.report.quality.channels{ci};indices=floor(nt/(16*double(lut.lut_hold_cycles)))+1;
  entries=uint32(lut.lut_entries(indices));phase=phase+double(bitand(entries,uint32(65535)))/65536;
  gain=gain.*double(bitshift(entries,-16))/65536;
  b.compensation_preview='Quantized base phase/amplitude plus actual H inverse LUT; offline DAC prediction only';
 else,b.compensation_preview='Quantized coherent stitching base polynomial; offline DAC prediction only';end
 b.preview_voltage_v=gain.*cos(2*pi*phase);
 % The frequency trace remains base DDS frequency. LUT phase jumps are not
 % silently differentiated into a smooth ideal curve or called measured RF.
 b.quantized_frequency_kind='base DDS before correction LUT; actual correction LUT retained in report.quality';
 b.analysis_config.reference_time_s=t;b.analysis_config.reference_frequency_hz=f;
end
b.actual_pulse_s=p.sample_count/fs;b.actual_start_hz=actual(1);b.actual_end_hz=actual(end);
b.quantization=struct('sample_count',p.sample_count,'sample_interval_s',1/fs, ...
 'first_phase_coefficients_q60',p.segments(1).phase,'first_amplitude_coefficients_q60',p.segments(1).amplitude, ...
 'initial_phase_deg',mod(double(p.segments(1).phase(1))/2^60*360,360), ...
 'digital_amplitude',double(p.segments(1).amplitude(1))/2^60, ...
 'display_precision','double display of Q60 coefficients; packet retains exact integers');
b.summary=sprintf('%s | 实际 %.9g us / %d DAC 样本 | 编译 %.9g → %.9g GHz | %d 字节；时域仅显示首段，非实测。', ...
 c.mode,b.actual_pulse_s*1e6,p.sample_count,actual(1)/1e9,actual(end)/1e9,numel(b.packet));
if advanced,b.summary=[b.summary sprintf('\nLFM H补偿=%d / 相干拼接=%d；时域为所选有效DAC量化基波及LUT；测量参考面需与实际CH%d接线一致。',cfg.compensation,s.stitch_enabled,c.scope_signal_channel)];end
if isfield(cfg.panel_metadata,'compensation_notice')
 b.summary=[b.summary newline cfg.panel_metadata.compensation_notice];
end
if isfield(cfg.panel_metadata,'h_boundary_notice'),b.summary=[b.summary newline cfg.panel_metadata.h_boundary_notice];end
if advanced && cfg.compensation && strcmp(c.comp_amp_policy,'raw_fullscale'),b.summary=[b.summary newline '幅度补偿：原始H幅度及相位，不进行多点平滑；两路共同归一化至满量程；通道幅度作为相对权重，0仍关闭。未经本次RF质量验证。'];end
if advanced,b.summary=[b.summary sprintf('\n当前重复周期 %.9g us。',c.pri_s*1e6)];end
if advanced && cfg.compensation
 for ci=1:numel(b.report.quality.channels)
  qc=b.report.quality.channels{ci};
  if isfield(qc,'resolution_adapted') && qc.resolution_adapted
   b.summary=[b.summary sprintf('\nDAC%d 补偿表已自动调整：hold %g → %g，%g 条；采用容量允许的最细更新间隔；质量指标仅供参考，非实测。',ci-1,qc.requested_hold_cycles,double(qc.lut_hold_cycles),double(qc.lut_length))];
  end
 end
end

if isfield(cfg.panel_metadata,'h_coverage')
 for hc=cfg.panel_metadata.h_coverage
  b.summary=[b.summary sprintf('\nDAC%d H边缘延伸：低端 %.6g GHz，高端 %.6g GHz。',hc.channel,hc.held_edge_width_hz/1e9)];
 end
end
if advanced && strcmp(b.config.scope_reference_plane,'chassis_rf')
 q=radarlab.measurementConfig(b.config,b);
 if q.measurement_reference_verified
  tt=linspace(0,q.pulse_s,4096)';base=q.f0_hz+(q.f1_hz-q.f0_hz)*tt/q.pulse_s;quant=nan(size(tt));
  for ci=1:numel(b.report.profiles)
   row=b.report.profiles(ci);if ~row.enabled,continue,end
   ns=round((tt+q.pulse_start_s)*fs)-row.start_sample;
   for si=1:numel(row.segments)
    seg=row.segments(si);mask=ns>=seg.start_word*16 & ns<min(row.sample_count,(seg.start_word+seg.length_words)*16);v=ns(mask)-seg.start_word*16;ph=double(seg.phase);
    quant(mask)=(ph(2)+v*ph(3)+v.*(v-1)/2*ph(4))/2^60*fs+cfg.quality.mapping.ch(row.channel+1).rf_offset_hz;
   end
  end
  b.reference_time_s=tt;b.reference_frequency_hz=base;b.quantized_frequency_hz=quant;
  b.comp_rf_reference=true;
  b.summary=[b.summary newline sprintf('当前频率预览为机箱目标RF %.6g→%.6g GHz；时域仍为所选有效DAC短片段，间隔不伪造输出。',q.f0_hz/1e9,q.f1_hz/1e9)];
 end
end
end

