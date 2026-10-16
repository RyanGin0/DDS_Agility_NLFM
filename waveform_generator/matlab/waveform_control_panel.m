function app=waveform_control_panel(root)
% Minimal RF-only frontend; opening/previewing never accesses instruments.
if nargin<1,root=fileparts(fileparts(mfilename('fullpath')));end
assert(isempty(findall(groot,'Type','figure','Tag','DDSLabControl')), ...
 '请先关闭旧版控制面板，再打开新版，避免两个窗口同时控制 FPGA。关闭窗口不会停波。');
old=findall(groot,'Type','figure','Tag','DDSWaveformRF');
if ~isempty(old),app=old(1).UserData;figure(old(1));return,end
busy=false;preview=[];loaded=[];uncertain=false;last=[];device=[];loadedModel=[];running=false;
f=uifigure('Name','6.5–11.5 GHz 波形控制','Tag','DDSWaveformRF','Position',[80 80 1150 760]);
g=uigridlayout(f,[6 1]);g.RowHeight={42,42,220,'1x',44,60};g.BackgroundColor=[.96 .97 .98];
head=uigridlayout(g,[1 6]);head.ColumnWidth={160,'1x',130,85,100,100};
uilabel(head,'Text','RF 波形发生器','FontSize',20,'FontWeight','bold');
host=uieditfield(head,'text','Value','192.168.1.10','ValueChangedFcn',@edit);
uilabel(head,'Text','TCP 端口');port=uieditfield(head,'numeric','Value',5001,'Limits',[1 65535],'RoundFractionalValues','on','ValueChangedFcn',@edit);
uibutton(head,'Text','连接 / 状态','ButtonPushedFcn',@(~,~)run('status'));
uilabel(head,'Text','所有频率为 RF');
line=uigridlayout(g,[1 4]);line.ColumnWidth={100,'1x',100,130};uilabel(line,'Text','波形模式');
mode=uidropdown(line,'Items',{'CW 点频','直出 LFM','补偿 LFM','二次 NLFM','多频点捷变频'},'ItemsData',{'cw','lfm','quality','nlfm','cw_hopping'},'Value','cw','ValueChangedFcn',@modeChanged);
uilabel(line,'Text','PRI / us');pri=uieditfield(line,'numeric','Limits',[.0025 1000],'Value',1000,'ValueChangedFcn',@edit);
area=uipanel(g,'Title','参数');stack=uigridlayout(area,[1 1]);stack.Padding=[5 5 5 5];
pair=uitable(stack,'Data',{true,7,8.8,500,0,1,0;true,9.2,11,500,0,1,0}, ...
 'ColumnName',{'启用','起频 / GHz','止频 / GHz','脉宽 / us','起点 / us','幅度 0–1','初相位 / °'}, ...
 'RowName',{'CH0 · 6.5–9','CH1 · 9–11.5'},'ColumnEditable',true(1,7),'CellEditCallback',@edit);
globalGrid=uigridlayout(stack,[4 6]);globalGrid.Layout.Row=1;globalGrid.Layout.Column=1;
globalGrid.RowHeight={36,36,32,'1x'};
uilabel(globalGrid,'Text','起频 / GHz');a=uieditfield(globalGrid,'numeric','Limits',[6.5 11.5],'Value',6.5,'ValueChangedFcn',@edit);
uilabel(globalGrid,'Text','止频 / GHz');b=uieditfield(globalGrid,'numeric','Limits',[6.5 11.5],'Value',11.5,'ValueChangedFcn',@edit);
uilabel(globalGrid,'Text','总脉宽 / us');width=uieditfield(globalGrid,'numeric','Value',500,'Limits',[1 1000],'ValueChangedFcn',@edit);
modelLabel=uilabel(globalGrid,'Text','H 模型');model=uieditfield(globalGrid,'text','ValueChangedFcn',@edit);model.Layout.Column=[2 5];
choose=uibutton(globalGrid,'Text','选择 MAT…','ButtonPushedFcn',@chooseModel);
gainLabel=uilabel(globalGrid,'Text','幅度 0–1');gain=uieditfield(globalGrid,'numeric','Value',1,'Limits',[0 1],'ValueChangedFcn',@edit);
phaseLabel=uilabel(globalGrid,'Text','初相位 / °');phase=uieditfield(globalGrid,'numeric','Value',0,'ValueChangedFcn',@edit);
note=uilabel(globalGrid,'WordWrap','on');note.Layout.Row=4;note.Layout.Column=[1 6];
cwGrid=uigridlayout(stack,[1 1]);cwGrid.Layout.Row=1;cwGrid.Layout.Column=1;
cwEditor=cw_hop_editor(cwGrid,@()edit());freq=cwEditor.Frequency;codes=cwEditor.Codes;amp=cwEditor.Amplitude;
plotGrid=uigridlayout(g,[1 2]);ax=uiaxes(plotGrid);env=uiaxes(plotGrid);
bar=uigridlayout(g,[1 4]);bar.ColumnWidth={'1x','1x','1x','1x'};
actions={'preview','load','start','stop'};labels={'1  预览波形','2  预装到 FPGA','3  开始输出','停止输出'};buttons=gobjects(1,4);
for k=1:4,action=actions{k};buttons(k)=uibutton(bar,'Text',labels{k},'ButtonPushedFcn',@(~,~)run(action));end
state=uitextarea(g,'Editable','off','Value',{'未连接；打开面板不出波。频率均为混频滤波后的 RF。'});
app=struct('Figure',f,'Execute',@run,'ReadSettings',@read,'GetConfig',@()rf_waveform_config(read(),root), ...
 'Mode',mode,'Channels',pair,'StartGHz',a,'StopGHz',b,'WidthUs',width,'Model',model,'PRI',pri, ...
 'CWFrequency',freq,'CWCodes',codes,'CWAmplitude',amp,'Amplitude',gain,'Phase',phase,'Status',state,'CWEditor',cwEditor,'GetResult',@getResult);
f.UserData=app;modeChanged();
 function result=getResult
  result=last;
 end
 function p=read
  p=struct('mode',mode.Value,'host',host.Value,'port',port.Value,'pri',pri.Value, ...
   'channels',{pair.Data},'start',a.Value,'stop',b.Value,'width',width.Value,'model',model.Value,'amplitude',gain.Value,'phase',phase.Value);
  p.cw=cwEditor.Read();
 end
 function modeChanged(varargin)
  pair.Visible=on(ismember(mode.Value,{'cw','lfm'}));globalGrid.Visible=on(ismember(mode.Value,{'quality','nlfm'}));cwGrid.Visible=on(strcmp(mode.Value,'cw_hopping'));
  pair.Layout.Row=1;pair.Layout.Column=1;
  pair.ColumnEditable=[true true ~strcmp(mode.Value,'cw') true true true true];
  if strcmp(mode.Value,'cw'),pair.ColumnName{2}='频率 / GHz';else,pair.ColumnName{2}='起频 / GHz';end
  pri.Enable=on(~strcmp(mode.Value,'cw_hopping'));
  if strcmp(mode.Value,'cw_hopping'),buttons(3).Text='3  等待外触发';else,buttons(3).Text='3  开始输出';end
  q=strcmp(mode.Value,'quality');model.Visible=on(q);modelLabel.Visible=on(q);choose.Visible=on(q);
  gain.Visible=on(q);gainLabel.Visible=on(q);phase.Visible=on(q);phaseLabel.Visible=on(q);
  if q,width.Value=1000;note.Text='自动在 9 GHz 按采样点切分；每路最长 500 us。不对称频段的总脉宽上限小于 1000 us，超限时显示可用上限。加载当前机箱 H 模型，不启用渐变交接。';
  else,width.Value=500;note.Text='单条二次频率轨迹，总长 1–500 us；跨 9 GHz 自动切分两路。目前跨频带支持升频，单频带支持升降频。';end
  edit();
 end
 function edit(varargin)
  preview=[];loaded=[];buttons(2).Enable='off';buttons(3).Enable='off';
  cla(ax);cla(env);state.Value={'参数已修改；请重新预览、预装。已有 FPGA 输出不会随编辑改变。'};
 end
 function chooseModel(varargin)
  [name,path]=uigetfile('*.mat','选择当前机箱 H 模型');if isequal(name,0),return,end
  model.Value=fullfile(path,name);edit();
 end
 function out=run(action)
  out=[];if busy,return,end
  busy=true;set(buttons,'Enable','off');cleanup=onCleanup(@()release());
  controls={mode,pri,host,port,pair,a,b,width,model,choose,freq,codes,amp,gain,phase};
  for kControl=1:numel(controls),controls{kControl}.Enable='off';end
  try
   drawnow;p=read();
   if ismember(action,{'stop','status'})
    % Always address the last contacted target, even after editing draft fields.
    if ~isempty(device),p=device;end
    cfg=rf_waveform_config(p,root,true);
    if strcmp(p.mode,'cw_hopping'),cfg=cw_hop_connection(root,p.host,p.port);end
   elseif strcmp(action,'preview') && strcmp(p.mode,'cw_hopping')
    cfg=struct('cw_sequence',p.cw);
   else
    cfg=rf_waveform_config(p,root);
   end
   if strcmp(action,'load'),assert(isequaln(preview,p),'请先预览当前参数。');assert(~uncertain,'上次操作结果未知，请先停止。');loaded=[];end
   if strcmp(action,'start')
    assert(isequaln(loaded,p)&&~uncertain&&~running,'参数或模式已改变、已运行或状态未知；请停止后重新预装。');
    if strcmp(p.mode,'quality'),assert(isequaln(loadedModel,cfg.panel_metadata),'H 模型文件已改变，请重新预览、预装。');end
   end
   if ~strcmp(action,'preview'),device=p;end
   cwTransport=strcmp(p.mode,'cw_hopping');
   if ismember(action,{'status','stop','load'})
    % The normal PLAN_STATUS API is rejected while the CW API owns PL.
    % CWQ2's read-only status works in either mode and identifies ownership.
    canProbe=cwTransport;probeCfg=cfg;
    % Existing active firmware remains usable for the other waveform modes.
    % Only send CWQ2 probes to the explicitly paired CWQ2 build.
    if ~cwTransport && isfile(fullfile(root,'delivery','pending_frequency_hopping.json'))
     candidateCfg=cw_hop_connection(root,p.host,p.port);
     canProbe=isequal(candidateCfg.fpga.expected_build_id,cfg.fpga.expected_build_id);
     if canProbe,probeCfg=candidateCfg;end
    end
    probe=struct('status',struct('mode',0));
    if canProbe,probe=cw_hop_control('status',probeCfg);end
    if probe.status.mode==3
     if strcmp(action,'load') && ~cwTransport
      halted=cw_hop_control('stop',probeCfg);
      assert(~halted.status.running,'多频点输出未停止，不能预装其他波形。');
     elseif ismember(action,{'status','stop'})
      cwTransport=true;cfg=probeCfg;device.mode='cw_hopping';
     end
    end
   end
   if cwTransport,out=cw_hop_control(action,cfg);else,out=waveform_controller(action,cfg);end
   last=out;
   if strcmp(action,'preview'),plotRF(p);preview=p;state.Value={'离线编译通过；尚未预装或出波。'};
   else
    if isfield(out,'unknown_outcome'),uncertain=out.unknown_outcome;end
    if isfield(out,'status')
     st=out.status;assert(all(isfield(st,{'preloaded','effective'})),'未收到完整 FPGA 状态，请停止后重试。');
     fault=false;if isfield(st,'fault'),fault=st.fault;end
     if isfield(st,'hardware_fault'),fault=st.hardware_fault;end
     running=logical(st.effective);if cwTransport,running=logical(st.running);end
     if cwTransport && strcmp(action,'stop') && ~running,uncertain=false;end
     if strcmp(action,'load') && st.preloaded && ~uncertain && ~fault
      loaded=p;if strcmp(p.mode,'quality'),loadedModel=cfg.panel_metadata;end
     end
     if strcmp(action,'stop') && ~uncertain && ~running,loaded=[];end
     if fault,loaded=[];end
     state.Value={sprintf('已收到回复 | 已预装=%d | 已生效=%d | FAULT=%d',st.preloaded,st.effective,fault), ...
      '多频点模式：开始后等待首次外触发；每个有效外触发切换一次，随机相邻不重复。'};
    else
     uncertain=true;state.Value={'未获得完整 FPGA 状态，请查询状态并停止；不会自动重发。'};
    end
   end
  catch err
   if ~ismember(action,{'preview','status'}),uncertain=true;loaded=[];end
   last=struct('operation',action,'state','ERROR','error',err.message,'identifier',err.identifier);
   state.Value={['操作未完成：' err.message]};if nargout,rethrow(err);end
  end
 end
 function release
  busy=false;buttons(1).Enable='on';buttons(4).Enable='on';
  controls={mode,pri,host,port,pair,a,b,width,model,choose,freq,codes,amp,gain,phase};
  for kControl=1:numel(controls),controls{kControl}.Enable='on';end
  pri.Enable=on(~strcmp(mode.Value,'cw_hopping'));
  buttons(2).Enable=on(~isempty(preview)&&~uncertain);buttons(3).Enable=on(~isempty(loaded)&&~uncertain&&~running);
 end
 function plotRF(p)
  cla(ax);cla(env);hold(ax,'on');hold(env,'on');
  if strcmp(p.mode,'cw_hopping')
   q=cw_hop_plan(p.cw);
   if strcmp(q.hop_mode,'random')
    n=1:numel(q.rf_GHz);scatter(ax,n,q.rf_GHz);scatter(env,n,q.amplitude*q.point_gain);xlabel(ax,'候选频点编号（非切换顺序）');xlabel(env,'候选频点编号');
   else
    n=1:numel(q.codes);stairs(ax,[n n(end)+1],q.rf_GHz(q.codes([1:end end])));stairs(env,[n n(end)+1],q.amplitude*q.point_gain(q.codes([1:end end])));xlabel(ax,'码元序号 / 外触发推进');xlabel(env,'码元序号');
   end
  elseif ismember(p.mode,{'quality','nlfm'})
   t=linspace(0,p.width,1001);u=t/p.width;if strcmp(p.mode,'nlfm'),u=u.^2;end
   level=1;if strcmp(p.mode,'quality'),level=p.amplitude;end
   plot(ax,t,p.start+(p.stop-p.start)*u);plot(env,[0 p.width],level*[1 1]);xlabel(ax,'时间 / us');xlabel(env,'时间 / us');
  else
   for c=1:2
    r=p.channels(c,:);if ~r{1},continue,end
    t=[r{5} r{5}+r{4}];stop=r{3};if strcmp(p.mode,'cw'),stop=r{2};end
    plot(ax,t,[r{2} stop],'DisplayName',sprintf('CH%d',c-1));plot(env,t,[r{6} r{6}]);
   end
   xlabel(ax,'时间 / us');xlabel(env,'时间 / us');
  end
  ylabel(ax,'RF / GHz');ylim(ax,[6.4 11.6]);grid(ax,'on');ylabel(env,'目标幅度');ylim(env,[0 1.1]);grid(env,'on');
  title(ax,'目标 RF 轨迹（非实测）');title(env,'目标包络（H 修正量不在此图中）');hold(ax,'off');hold(env,'off');
 end
end
function v=on(b)
if b,v='on';else,v='off';end
end
