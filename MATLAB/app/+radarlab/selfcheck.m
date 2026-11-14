function r=selfcheck(root,dataRoot)
% Environment and actual four-mode compiler checks, never accesses hardware.
if nargin<2,paths=radarlab.Paths.get(root);dataRoot=paths.data_dir;end
rows={};passed=true;
add('MATLAB', '通过',version);
required={'uiaxes','exportgraphics','uifigure','uigridlayout','tcpclient','jsonencode','fft'};
for k=1:numel(required)
 if exist(required{k},'file') || exist(required{k},'builtin'),add(required{k},'通过','函数可用');
 else,add(required{k},'失败','必需函数缺失');passed=false;end
end
add('MATLAB 许可','通过','当前 MATLAB 会话已运行；附加工具许可按实际调用检测。');
if exist('spectrogram','file') && exist('kaiser','file') && license('test','Signal_Toolbox')
 add('LSY STFT线性度','通过','Signal Processing Toolbox 函数/许可可用；实际拟合由分析按钮执行。');
else
 add('LSY STFT线性度','警告','缺少 Signal Processing Toolbox；LFM线性度不可用，波形生成仍可用。');
end
try
 folder=dataRoot;if ~isfolder(folder),mkdir(folder);end
 path=[tempname(folder) '.tmp'];f=fopen(path,'w');assert(f>=0);fclose(f);delete(path);add('数据目录','通过',folder);
catch e
 add('数据目录','失败',e.message);passed=false;
end
for mode={'CW','LFM','NLFM','HOP'}
 try
  c=radarlab.defaults;c.mode=mode{1};b=radarlab.compile(c,root);
  assert(~isempty(b.packet));
  if strcmp(c.mode,'HOP'),assert(numel(b.cfg.cw_sequence.codes)==256 && size(b.report.point_commands,1)==256);end
  add([mode{1} ' 实际编译'],'通过',b.summary);
 catch e
  add([mode{1} ' 实际编译'],'失败',e.message);passed=false;
 end
end
try
 q=radarlab.defaults();q.frequency_input='RF';q.mode='NLFM';q.f0_hz=6.5e9;q.f1_hz=11.5e9;q.pulse_s=500e-6;q.pri_s=.001;
 b=radarlab.compile(q,root);assert(b.report.digital_seam_state_exact);
 add('6.5–11.5GHz全局NLFM','通过',b.summary);
catch e,add('6.5–11.5GHz全局NLFM','失败',e.message);passed=false;end
r=struct('status','OFFLINE_CHECK_FAILED','offline_pass',passed,'hardware_accessed',false, ...
 'hardware_validation','尚未验证','rows',{rows},'timestamp',char(datetime('now','Format','yyyy-MM-dd HH:mm:ss')));
r.checks=cell2struct(rows,{'name','status','detail'},2);
if passed,r.status='OFFLINE_CHECK_PASS';end
r.detailed_rows=rows;
names=string(rows(:,1));
summary={};
summarize('MATLAB',names=="MATLAB",'当前 MATLAB 可用');
summarize('函数库',ismember(names,[string(required) "LSY STFT线性度"]),'界面、通信及分析函数库可用');
summarize('波形功能',contains(names,'实际编译') | names=="6.5–11.5GHz全局NLFM",'CW、LFM、NLFM、捷变频离线编译可用');
summarize('数据保存',names=="数据目录",'数据保存目录可写');
r.rows=summary;
if passed,r.summary='自检完成：基础离线功能可用；各项结果见下表。';else,r.summary='自检完成：部分功能不可用，见下表原因。';end
 function summarize(label,mask,success)
  selected=rows(mask,:);
  if isempty(selected),state='未检查';detail='未获得检查结果';
  elseif any(strcmp(selected(:,2),'失败')),state='不可用';detail=strjoin(selected(strcmp(selected(:,2),'失败'),3),'；');
  elseif any(ismember(selected(:,2),{'警告','无法验证'})),state='部分可用';detail=strjoin(selected(ismember(selected(:,2),{'警告','无法验证'}),3),'；');
  else,state='可用';detail=success;end
  summary(end+1,:)={label,state,detail};
 end

 function add(name,status,detail),rows(end+1,:)={name,status,detail};end
end
