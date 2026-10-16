function cfg=rf_waveform_config(p,root,connectionOnly)
% RF-facing laboratory interface. No device access.
if nargin<3,connectionOnly=false;end
s=waveform_config('defaults','nlfm');s.fpga_host=p.host;s.fpga_port=p.port;
if connectionOnly,cfg=waveform_config(s,root,true);return,end
if strcmp(p.mode,'cw_hopping')
 cfg=cw_hop_connection(root,p.host,p.port);cfg.cw_sequence=p.cw;return
end
validateattributes(p.pri,{'numeric'},{'scalar','finite','positive','<=',1000});s.pri_us=p.pri;
lo=[6050 8550];bands=[6500 9000;9000 11500];
if ismember(p.mode,{'cw','lfm'})
 r=p.channels;assert(iscell(r)&&isequal(size(r),[2 7]),'需要两行通道参数。');
 for c=1:2
  enabled=r{c,1};assert(islogical(enabled)&&isscalar(enabled),'通道启用须为逻辑值。');
  a=r{c,2}*1000;b=r{c,3}*1000;if strcmp(p.mode,'cw'),b=a;end
  if enabled
   validateattributes([a b],{'numeric'},{'finite','>=',bands(c,1),'<=',bands(c,2)});
   validateattributes(r{c,4},{'numeric'},{'scalar','finite','positive','<=',500});
   validateattributes(r{c,5},{'numeric'},{'scalar','finite','nonnegative'});
   assert(r{c,4}+r{c,5}<=p.pri,'通道起点加脉宽不能超过 PRI。');
  end
  validateattributes(r{c,6},{'numeric'},{'scalar','finite','>=',0,'<=',1});
  validateattributes(r{c,7},{'numeric'},{'scalar','finite'});
  if ~enabled,a=bands(c,1);b=a;end
  s.channels(c,:)={upper(p.mode),a-lo(c),b-lo(c),r{c,4},r{c,5},r{c,6},r{c,7},0,0,1,enabled};
 end
else
 a=p.start*1000;b=p.stop*1000;T=p.width;
 validateattributes([a b],{'numeric'},{'finite','>=',6500,'<=',11500});
 validateattributes(T,{'numeric'},{'scalar','finite','positive','<=',1000});
 assert(a~=b,'扫频起止频率不能相同；点频请选择 CW。');
 assert(T<=p.pri,'总脉宽不能超过 PRI。');
 if strcmp(p.mode,'nlfm')
  assert(T>=1 && T<=500,'二次 NLFM 总脉宽为 1–500 us。');
  if min(a,b)<9000 && max(a,b)>9000
   assert(a<b,'当前全局双路 NLFM 编译器仅支持跨 9 GHz 的升频；单路支持升降频。');
   s.global_nlfm_duration_us=T;
   s.global_nlfm_rf_mapping=struct('lo_hz',lo*1e6,'start_hz',a*1e6,'stop_hz',b*1e6,'seam_hz',9e9);
   s.channels={'NLFM',a-lo(1),9000-lo(1),T,0,1,0,0,0,1,true;'NLFM',9000-lo(2),b-lo(2),T,0,1,0,0,0,1,true};
  else
   c=1+(min(a,b)>=9000);s.channels(:,11)={false};
   s.channels(:,4)={T};s.channels(:,5)={0};
   s.channels(c,:)={'NLFM',a-lo(c),b-lo(c),T,0,1,0,0,0,1,true};
  end
 else
  assert(strcmp(p.mode,'quality'),'未知模式');
  assert(min(a,b)<9000 && max(a,b)>9000,'补偿拼接 LFM 需要跨越 9 GHz；单路请选择直出 LFM。');
  s.experiment='lfm';s.compensation_enabled=true;s.quality_file=p.model;
  gain=1;phase=0;
  if isfield(p,'amplitude'),gain=p.amplitude;end
  if isfield(p,'phase'),phase=p.phase;end
  validateattributes(gain,{'numeric'},{'scalar','finite','>=',0,'<=',1});
  validateattributes(phase,{'numeric'},{'scalar','finite'});
  s.stitch_start_mhz=a;s.stitch_stop_mhz=b;s.stitch_enabled=false;
  % Assign each actual sample to its own RF passband. The seam is an
  % exclusive end for the first channel, not a second calibrated sample.
  totalSamples=round(T*6400);
  splitSamples=ceil(totalSamples*(9000-a)/(b-a));
  T=totalSamples/6400;split=splitSamples/6400;
  maxTotal=500*abs(b-a)/max(abs([9000-a,b-9000]));
  for c=1:2
   if (c==1)==(a<b),origin=0;duration=split;else,origin=split;duration=T-split;end
   assert(duration<=500,'自动分配后 CH%d 长度 %.6g us 超过 500 us；此频段总脉宽上限约 %.6g us。',c-1,duration,maxTotal);
   s.channels(c,:)={'LFM',450,2950,duration,origin,gain,phase,0,0,1,true};
  end
 end
end
cfg=waveform_config(s,root);
if strcmp(p.mode,'quality')
 m=cfg.quality.mapping.ch;
 assert(all(abs([m.rf_offset_hz]-lo*1e6)<1) && all([m.frequency_sign]==1) && all([m.nyquist_zone]==1), ...
  'H 模型不属于当前双上边带机箱（LO 6.05 / 8.55 GHz，双 Nyq1）。');
end
cfg.ui=struct('plot',false,'verbose',false);
end
