function issues=validateInputs(c,root,captureName)
% Fast local checks only. No compile, instrument commands, or global RNG.
if nargin<3,captureName='';end
cap=radarlab.capabilities();
issues=struct('wave',{{}},'scope',{{}},'device',{{}},'capture',{{}},'fpga',{{}},'scopeDevice',{{}});
general=strcmp(c.mode,'NLFM') && strcmp(c.nlfm_model,'general');
advanced=strcmp(c.mode,'LFM') && (c.lfm_custom_channels || c.compensation_enabled || c.stitch_enabled);
% Preview maps automatic RF allocation before compiling. Validate that same
% projection without changing the user's saved draft or an existing preload.
effective=c;
if advanced && c.comp_rf_auto && ~c.stitch_enabled
 try,effective=radarlab.mapCompRF(c);
 catch failure,issues.wave{end+1}=['RF分配参数：' failure.message];end
end
check('wave',ismember(c.mode,{'CW','LFM','NLFM','HOP'}),'波形类型必须为CW、LFM、NLFM或HOP。');
check('wave',finite(c.amplitude)&&c.amplitude>=0&&c.amplitude<=1,'幅度必须在0～1之间，例如0.5。');
check('wave',finite(c.phase_deg),'初始相位必须为有限数值（单位°）。');
check('wave',finite(c.pulse_s)&&c.pulse_s>0,'脉宽必须大于0。');
check('wave',finite(c.pri_s)&&c.pri_s>0,'重复周期必须大于0。');
if ~advanced && ~strcmp(c.mode,'HOP')
 check('wave',finite(c.pri_s)&&finite(c.pulse_s)&&c.pri_s>=c.pulse_s,'重复周期必须大于或等于脉宽；请增大周期或缩短脉宽。');
end
if ~strcmp(c.mode,'HOP')
 check('wave',finite(effective.pri_s)&&effective.pri_s<=cap.pri_max_s,'当前固件的重复周期不得超过1000 us。');
 check('wave',finite(effective.pri_s)&&abs(effective.pri_s-round(effective.pri_s*cap.timing_clock_hz)/cap.timing_clock_hz)<=1e-15,'重复周期须为2.5 ns的整数倍。');
 if ~advanced && ~general && finite(c.pulse_s) && finite(c.f0_hz) && finite(c.f1_hz)
  cross=strcmp(c.frequency_input,'RF') && min(c.f0_hz,c.f1_hz)<cap.rf_split_hz && max(c.f0_hz,c.f1_hz)>cap.rf_split_hz;
  if strcmp(c.mode,'LFM') && cross
   count=round(c.pulse_s*cap.sample_rate_hz);split=ceil(count*(cap.rf_split_hz-c.f0_hz)/(c.f1_hz-c.f0_hz));
   widths=[split,count-split]/cap.sample_rate_hz;
   check('wave',all(widths>=cap.pulse_min_s & widths<=cap.pulse_max_s),'跨9 GHz分配后，每路脉宽须为0.16～500 us。');
  else
   lower=cap.pulse_min_s;if strcmp(c.mode,'NLFM') && cross,lower=cap.nlfm_cross_min_s;end
   check('wave',c.pulse_s>=lower&&c.pulse_s<=cap.pulse_max_s,sprintf('当前模式脉宽须为%.3g～500 us。',lower*1e6));
  end
 end
end
if strcmp(c.mode,'HOP')
 check('wave',finite(c.seed)&&c.seed==fix(c.seed)&&c.seed>=1&&c.seed<=cap.max_seed,'随机种子须为1～4294967295之间的整数。');
 if c.hop_custom_table
  f=c.hop_custom_hz;n=numel(f);
  check('wave',n>=1&&n<=cap.hop_max_points&&isreal(f)&&all(isfinite(f(:)))&&all(f(:)>=cap.rf_band_hz(1)&f(:)<=cap.rf_band_hz(2)),'频点表须填写1～256个6.5～11.5 GHz的数值，用英文逗号分隔，例如6.5,7.25,9.1。');
  check('wave',numel(unique(f))==n,'频点表不要重复定义同一频率；请在码流中重复使用对应索引。');
  if strcmp(c.hop_mode,'sequence'),try,radarlab.validateHopIndices(c.codes,n);catch e,issues.wave{end+1}=e.message;end,end
 else
  n=c.hop_point_count;
  check('wave',finite(n)&&n==fix(n)&&n>=1&&n<=cap.hop_max_points,'范围点数须为1～256之间的整数。');
  check('wave',finite(c.hop_min_hz)&&finite(c.hop_max_hz)&&c.hop_min_hz>=cap.rf_band_hz(1)&&c.hop_max_hz<=cap.rf_band_hz(2)&&c.hop_max_hz>=c.hop_min_hz,'跳频范围须在6.5～11.5 GHz内，上限不得小于下限。');
  check('wave',n<=1||c.hop_max_hz>c.hop_min_hz,'多个等间隔频点需要上限大于下限，单频请选择1个点。');
 end
 if strcmp(c.hop_mode,'random'),check('wave',n>=2,'FPGA随机跳变至少需要2个不同频点。');end
else
 if general
  check('wave',~isempty(c.nlfm_input),'请选择 NLFM 频率函数或时间–频率表。');
  check('wave',finite(c.pulse_s)&&c.pulse_s>=cap.pulse_min_s&&c.pulse_s<=cap.pulse_max_s,'通用 NLFM 脉宽须为 0.16–500 us。');
  if c.compensation_enabled
   check('wave',isfile(radarlab.Paths.model(root,c.quality_file)),'请选择已绑定的 H 模型。');
  end
 elseif ~advanced
  f=[c.f0_hz c.f1_hz];if strcmp(c.mode,'CW'),f=c.f0_hz;end
  if strcmp(c.frequency_input,'RF'),lo=cap.rf_band_hz(1);hi=cap.rf_band_hz(2);msg='目标RF频率须在6.5～11.5 GHz之间。';else,lo=cap.dac_band_hz(1);hi=cap.dac_band_hz(2);msg='DAC频率须在0～3.2 GHz之间。';end
  check('wave',isnumeric(f)&&isreal(f)&&all(isfinite(f))&&all(f>=lo&f<=hi),msg);
  if ~strcmp(c.mode,'CW'),check('wave',c.f0_hz~=c.f1_hz,'扫频起始和终止频率不能相同；单频输出请选择CW。');end
  if strcmp(c.mode,'NLFM')&&strcmp(c.frequency_input,'RF'),check('wave',~(c.f0_hz>cap.rf_split_hz&&c.f1_hz<cap.rf_split_hz),'当前NLFM跨9 GHz仅支持升频；请交换起止频率，或在单侧频段内下扫。');end
 end
 if c.compensation_enabled&&strcmp(c.mode,'LFM')
  path=radarlab.Paths.model(root,c.quality_file);
  check('wave',isfile(path),'H模型未找到；请点击“选择补偿 MAT”选择有效模型文件。');
  check('wave',all([c.stitch_start_mhz c.stitch_stop_mhz]>=cap.rf_band_hz(1)/1e6&[c.stitch_start_mhz c.stitch_stop_mhz]<=cap.rf_band_hz(2)/1e6),'补偿目标RF起止频率须在6.5～11.5 GHz之间。');
 end
 if advanced
  try
   rows=effective.compensation_channels;active=cell2mat(rows(:,11));
   check('wave',islogical(active)&&any(active),'至少启用一路DAC，启用列须为逻辑值。');
   for j=find(active(:))'
    v=cell2mat(rows(j,2:9));
    check('wave',isnumeric(v)&&isreal(v)&&all(isfinite(v))&&v(3)>=cap.pulse_min_s*1e6&&v(3)<=cap.pulse_max_s*1e6&&v(4)>=0&&v(5)>=0&&v(5)<=1,'通道参数须为有限实数；脉宽0.16～500 us、延迟≥0、相对幅度0～1。');
    check('wave',(v(3)+v(4))*1e-6<=effective.pri_s+1e-15,'通道延迟加脉宽不能超过重复周期；请增大周期。');
   end
  catch e,issues.wave{end+1}=['通道参数：' e.message];end
 end
end
for name={'scope_sample_rate_hz','scope_range_s','scope_scale_v','scope_attenuation','scope_timeout_s'}
 labels=struct('scope_sample_rate_hz','采样率','scope_range_s','时间范围','scope_scale_v','垂直量程','scope_attenuation','衰减倍率','scope_timeout_s','采集超时');
 check('scope',finite(c.(name{1}))&&c.(name{1})>0,[labels.(name{1}) '必须为大于0的有限数值。']);
end
for name={'scope_position_s','scope_level_v'},check('scope',finite(c.(name{1})),'触发位置与触发电平必须为有限数值，允许负值。');end
for name={'fpga_port','scope_port'},v=c.(name{1});group='fpga';if startsWith(name{1},'scope'),group='scopeDevice';end;check(group,finite(v)&&v==fix(v)&&v>=1&&v<=65535,[name{1} '须为1～65535之间的整数。']);end
for name={'fpga_host','scope_host'}
 v=strtrim(char(c.(name{1})));ok=~isempty(regexp(v,'^[A-Za-z0-9][A-Za-z0-9.\-]*$','once'));
 if ~isempty(regexp(v,'^[0-9.]+$','once')),a=str2double(strsplit(v,'.'));ok=numel(a)==4&&all(isfinite(a)&a>=0&a<=255&a==fix(a));end
 group='fpga';if startsWith(name{1},'scope'),group='scopeDevice';end
 check(group,ok,[name{1} '请填写有效IPv4地址或主机名，不要添加http://或端口。']);
end
check('scopeDevice',~isempty(strtrim(c.scope_model)),'仪器型号不能为空，例如UXR0134A。');
check('fpga',finite(c.fpga_timeout_s)&&c.fpga_timeout_s>0,'FPGA 连接超时必须大于0秒。');
check('fpga',strcmp(c.fpga_driver,'lab2_cwq2'),'当前 FPGA 仅安装 lab2_cwq2 驱动。');
check('scopeDevice',strcmp(c.scope_driver,'keysight_infiniium'),'当前示波器仅安装 keysight_infiniium 驱动。');
for kind={'scope'}
 settings=struct();names=radarlab.InstrumentConfig.fields(kind{1});
 for j=1:numel(names),settings.(names{j})=c.(names{j});end
 try,radarlab.InstrumentConfig.validateSettings(kind{1},settings);
 catch failure,issues.(kind{1}){end+1}=failure.message;end
end

name=strtrim(char(captureName));check('capture',isempty(regexp(name,'[<>:"/\\|?*\x00-\x1F]|[. ]$','once')),'采集名称不能含 <>:"/\|?* 等文件名字符，也不能以句点结尾；例如LFM_第1组。');
check('capture',isempty(regexpi(name,'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)','once')),'采集名称不能使用CON、NUL、COM1等Windows保留名。');
issues.device=[issues.fpga issues.scopeDevice];
 function check(group,ok,msg),if ~ok,issues.(group){end+1}=msg;end,end
end
function yes=finite(v),yes=isnumeric(v)&&isscalar(v)&&isreal(v)&&isfinite(v);end
