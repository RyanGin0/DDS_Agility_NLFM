function b=compileRF(c,root)
% RF targets -> existing dual-LO compiler; never accesses hardware.
cap=radarlab.capabilities(root);
validateattributes(c.amplitude,{'numeric'},{'scalar','real','finite','>=',0,'<=',1});
validateattributes(c.phase_deg,{'numeric'},{'scalar','real','finite'});
validateattributes(c.pulse_s,{'numeric'},{'scalar','real','finite','positive'});
validateattributes(c.pri_s,{'numeric'},{'scalar','real','finite','>=',c.pulse_s,'<=',cap.pri_max_s});
a=c.f0_hz;z=c.f1_hz;if strcmp(c.mode,'CW'),z=a;end
validateattributes(a,{'numeric'},{'scalar','real','finite','>=',cap.rf_band_hz(1),'<=',cap.rf_band_hz(2)});
validateattributes(z,{'numeric'},{'scalar','real','finite','>=',cap.rf_band_hz(1),'<=',cap.rf_band_hz(2)});
p=struct('host',c.fpga_host,'port',c.fpga_port,'pri',c.pri_s*1e6,'mode',lower(c.mode), ...
 'start',a/1e9,'stop',z/1e9,'width',c.pulse_s*1e6);
cross=min(a,z)<cap.rf_split_hz && max(a,z)>cap.rf_split_hz;
if strcmp(c.mode,'NLFM')
 assert(strcmp(c.nlfm_model,'quadratic'),'Radar:NLFM','当前固件仅支持二次NLFM');
 if cross,assert(c.phase_deg==0,'Radar:RFPhase','跨9GHz的全局NLFM编译器要求初相为0度');end
 cfg=rf_waveform_config(p,root);
else
 assert(ismember(c.mode,{'CW','LFM'}),'Radar:RFMode','不支持的RF模式');
 if strcmp(c.mode,'LFM'),assert(a~=z,'Radar:RFBand','LFM起止频率不能相同');end
 % Disabled profiles still need a valid descriptor inside the PRI. A fixed
 % 1 us placeholder used to reject otherwise valid 0.16..1 us RF pulses.
 placeholderWidth=min(1,c.pulse_s*1e6);
 rows={false,cap.rf_band_hz(1)/1e9,cap.rf_band_hz(1)/1e9,placeholderWidth,0,c.amplitude,c.phase_deg; ...
       false,cap.rf_split_hz/1e9,cap.rf_split_hz/1e9,placeholderWidth,0,c.amplitude,c.phase_deg};
 if cross
  total=round(c.pulse_s*cap.sample_rate_hz);split=ceil(total*(cap.rf_split_hz-a)/(z-a));cut=split/cap.sample_rate_hz;
  ch=1+(a>cap.rf_split_hz);other=3-ch;
  % Frequency endpoints at the exact passband boundary; durations quantized by compiler.
  rows(ch,:)={true,a/1e9,cap.rf_split_hz/1e9,cut*1e6,0,c.amplitude,c.phase_deg};
  rows(other,:)={true,cap.rf_split_hz/1e9,z/1e9,(c.pulse_s-cut)*1e6,cut*1e6,c.amplitude,c.phase_deg};
 else
  ch=1+(min(a,z)>=cap.rf_split_hz);rows(ch,:)={true,a/1e9,z/1e9,c.pulse_s*1e6,0,c.amplitude,c.phase_deg};
 end
 p.channels=rows;cfg=rf_waveform_config(p,root);
end
for j=1:2,cfg.ch(j).amplitude=c.amplitude;cfg.ch(j).phase_deg=c.phase_deg;end
% Keep network/acquisition settings separate from frequency compilation.
[settings,connection]=radarlab.settings(c,root);cfg.fpga=connection.fpga;cfg.scope=connection.scope;
[packet,report]=waveform.compile(cfg);fs=report.sample_rate_hz;count=round(c.pulse_s*fs);
assert(fs==cap.sample_rate_hz,'RadarLab:Capabilities','编译器采样率与固件能力描述不一致');
if isfield(report,'global_sample_count'),count=report.global_sample_count;end
t=unique(round(linspace(0,count-1,min(count,4096))))'/fs;T=count/fs;
ideal=a+zeros(size(t));if strcmp(c.mode,'LFM'),ideal=a+(z-a)*t/T;elseif strcmp(c.mode,'NLFM'),ideal=a+(z-a)*(t/T).^2;end
actual=nan(size(t));lo=cap.rf_lo_hz;mapping=cell(1,2);
for j=1:numel(report.profiles)
 row=report.profiles(j);ci=row.channel+1;
 mapping{ci}=struct('channel',row.channel,'enabled',row.enabled,'lo_hz',lo(ci),'start_s',row.start_sample/fs,'duration_s',row.sample_count/fs, ...
  'dac_start_hz',cfg.ch(ci).start_MHz*1e6,'dac_stop_hz',cfg.ch(ci).stop_MHz*1e6);
 if ~row.enabled,continue,end
 n=round(t*fs)-row.start_sample;
 for k=1:numel(row.segments)
  seg=row.segments(k);mask=n>=seg.start_word*16 & n<min(row.sample_count,(seg.start_word+seg.length_words)*16);
  v=n(mask)-seg.start_word*16;ph=double(seg.phase);
  actual(mask)=(ph(2)+v*ph(3)+v.*(v-1)/2*ph(4))/2^60*fs+lo(ci);
 end
end
assert(all(isfinite(actual)),'Radar:RFGap','编译结果未覆盖整个目标RF时间范围');
q=c;q.f1_hz=z;q.pulse_s=T;q.pulse_start_s=0;q.measurement_reference_verified=true;q.scope_reference_plane='chassis_rf';
q.reference_time_s=t;q.reference_frequency_hz=ideal;
b=struct('settings',settings,'cfg',cfg,'mode',c.mode,'config',c,'source','OFFLINE_COMPILED','packet',packet,'report',report, ...
 'packet_is_transport_frame',true,'rf_target',true,'rf_channels',{mapping},'analysis_config',q,'reference_time_s',t,'reference_frequency_hz',ideal, ...
 'quantized_frequency_hz',actual,'preview_time_s',[],'preview_voltage_v',[],'actual_pulse_s',T,'actual_start_hz',actual(1),'actual_end_hz',actual(end), ...
 'quantization',struct('sample_count',count,'sample_interval_s',1/fs,'rf_channels',{mapping}));
b.summary=sprintf('目标机箱RF %.9g→%.9g GHz，%.9g us；LO=6.05/8.55GHz，DAC有效范围0.45–2.95GHz。\n自动分配两路，%d字节；数字频率衔接不代表模拟相位无缝验收。',a/1e9,z/1e9,T*1e6,numel(packet));
row=report.profiles(find([report.profiles.enabled],1));seg=row.segments(1);n=(0:min(row.sample_count-1,8191))';
terms=[ones(size(n)) n n.*(n-1)/2 n.*(n-1).*(n-2)/6];
b.preview_time_s=n/fs;b.preview_voltage_v=(terms*double(seg.amplitude(:))/2^60).*cos(2*pi*(terms*double(seg.phase(:))/2^60));
b.preview_dac_channel=row.channel;b.preview_amplitude_unit='normalized digital amplitude';
if isfield(report,'split_us'),b.summary=[b.summary sprintf('\n全局二次NLFM实际切换时刻 %.9g us；两路共用全局Q60递推。',str2double(string(report.split_us)))];end
end
