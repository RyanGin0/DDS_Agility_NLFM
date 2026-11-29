function app=open(root,driver)
% Single front door; UI delegates hardware and experiments to Controller.
old=findall(groot,'Type','figure','Tag','RadarLabPlatform');
if ~isempty(old)
 app=old(1).UserData;
 requestedMock=nargin>=2 && isa(driver,'radarlab.MockHardware');
 sameRoot=isstruct(app) && isfield(app,'Controller') && sameFolder(app.Controller.Root,root);
 assert(sameRoot && app.Controller.Mock==requestedMock,'Radar:AppAlreadyOpen', ...
  '另一软件目录或设备模式的窗口已打开；请先关闭该窗口，再打开当前版本。');
 figure(old(1));return
end
appPaths=radarlab.Paths.get(root);addpath(root,appPaths.matlab_source_dir,appPaths.helper_scripts_dir);
runtime=radarlab.configureRuntime(appPaths);
if nargin<2,c=radarlab.Controller(root);else,c=radarlab.Controller(root,driver);end
uiBusy=false;inputError='';modelErrorPath='';modelErrorMessage='';poller=[];instrumentEditor=[];stopEpoch=uint64(0);
firmware=c.Firmware;
f=uifigure('Name','波形产生模块控制组件','Tag','RadarLabPlatform','Visible','off','Color',[.96 .97 .98]);
f.DeleteFcn=@(~,~)disposeApplication();
try
f.CloseRequestFcn=@closeWindow;
canvas=radarlab.ui.fixedCanvas(f,[1440 760]);
outer=uigridlayout(canvas,[3 1]);outer.RowHeight={56,'1x',72};outer.RowSpacing=6;outer.Padding=[10 8 10 8];
top=uigridlayout(outer,[2 4]);top.RowHeight={25,25};top.Padding=[0 0 0 0];
badges=gobjects(1,8);
for badgeIndex=1:numel(badges),badges(badgeIndex)=uilabel(top,'FontWeight','bold','WordWrap','on');end
body=uigridlayout(outer,[1 2]);body.ColumnWidth={'0.43x','0.57x'};body.Padding=[0 0 0 0];
left=uipanel(body,'Title','信号产生','FontSize',16);lg=uigridlayout(left,[4 1]);lg.RowHeight={300,'1x',46,70};lg.RowSpacing=6;lg.Padding=[8 8 8 8];
paramTabs=uitabgroup(lg);basicTab=uitab(paramTabs,'Title','基本波形');compTab=uitab(paramTabs,'Title','LFM的拼接与补偿');hopTab=uitab(paramTabs,'Title','捷变频');
callbacks=struct('Changed',@changed,'ModeChanged',@modeChanged,'SwapSweep',@swapSweep, ...
 'Act',@act,'ShowTable',@showHopTable,'ChooseModel',@chooseModel,'ShowModel',@showModel,'ChooseNLFM',@chooseNLFM,'ClearNLFM',@clearNLFM);
basic=radarlab.ui.buildBasicPage(basicTab,c.Config,callbacks);
hopPage=radarlab.ui.buildHoppingPage(hopTab,c.Config,callbacks);
compensation=radarlab.ui.buildCompensationPage(compTab,c.Config,callbacks);
[fields,fieldLabels,units]=pageFields({basic,hopPage,compensation});
buttons=struct();
mode=basic.Mode;direction=basic.Direction;limit=basic.Limit;frequencyInput=basic.FrequencyInput;
hpg=hopPage.Grid;hopMode=hopPage.Mode;hopSource=hopPage.Source;hopSourceLabel=hopPage.SourceLabel;
hopAmplitude=hopPage.Amplitude;hopPhase=hopPage.Phase;hopCodes=hopPage.Codes;hopCodesLabel=hopPage.CodesLabel;
hopFrequencies=hopPage.Frequencies;hopFrequenciesLabel=hopPage.FrequenciesLabel;
regen=hopPage.Regenerate;hopNote=hopPage.Note;
buttons.map_comp_rf=compensation.Map;
compPri=compensation.PRI;modelButton=compensation.ModelButton;
qualityPath=compensation.ModelPath;detailButton=compensation.DetailsButton;compStatus=compensation.Status;channelTable=compensation.Channels;
previewGrid=uigridlayout(lg,[2 1]);previewGrid.RowHeight={26,'1x'};previewGrid.RowSpacing=4;previewGrid.Padding=[0 0 0 0];
viewChoice=uidropdown(previewGrid,'Items',{'时域','频谱','频率轨迹','H 模型详情','256 条目'},'ValueChangedFcn',@(~,~)selectView());
plotHost=uigridlayout(previewGrid,[1 1]);plotHost.Padding=[0 0 0 0];viewPanels=gobjects(1,5);
for panelIndex=1:numel(viewPanels)
 viewPanels(panelIndex)=uipanel(plotHost,'BorderType','none','Visible','off');
 viewPanels(panelIndex).Layout.Row=1;viewPanels(panelIndex).Layout.Column=1;
end
plotHost.RowHeight={'1x'};plotHost.ColumnWidth={'1x'};
axT=axesIn(viewPanels(1));axF=axesIn(viewPanels(2));axQ=axesIn(viewPanels(3));mg=uigridlayout(viewPanels(4),[1 1]);modelTable=uitable(mg,'Data',{'状态','未选择模型'},'ColumnName',{'属性','模型详情'},'ColumnWidth',{150,'auto'});
htg=uigridlayout(viewPanels(5),[1 1]);hopTable=uitable(htg);selectView();
summary=uitextarea(lg,'Editable','off','Value',{'离线预览尚未生成。'});
bar=uigridlayout(lg,[2 4]);bar.RowHeight={32,32};bar.RowSpacing=4;bar.Padding=[0 0 0 0];
button(bar,'preview','生成预览');button(bar,'saveconfig','保存配置');button(bar,'loadconfig','加载配置');button(bar,'defaults','恢复波形默认');
button(bar,'preload','预加载到 FPGA');button(bar,'start','启动输出');button(bar,'stop','停止输出');button(bar,'save_default','设为下次默认');
buttons.stop.BackgroundColor=[.85 .22 .20];buttons.stop.FontColor=[1 1 1];buttons.start.BackgroundColor=[.92 .69 .25];
right=uitabgroup(body);selfTab=uitab(right,'Title','设备自检');deviceTab=uitab(right,'Title','设备连接');captureTab=uitab(right,'Title','示波器采集');analysisTab=uitab(right,'Title','质量分析');helpTab=uitab(right,'Title','使用说明');
sg=uigridlayout(selfTab,[3 1]);sg.RowHeight={45,45,'1x'};button(sg,'selfcheck','一键自检');selfStatus=uilabel(sg,'Text','离线环境：未检查。真实硬件输出：尚未验证。','WordWrap','on');selfResults=uitable(sg,'ColumnName',{'检查项','状态','原因'});
dg=uigridlayout(deviceTab,[4 1]);dg.RowHeight={40,150,70,'1x'};dg.Scrollable='on';
button(dg,'instruments','仪器配置：预设选择 / 完整参数 / JSON');
net=uigridlayout(dg,[4 4]);net.RowHeight={28,28,28,28};net.ColumnWidth={90,'1x',90,'1x'};net.Padding=[0 0 0 0];
addText(net,'fpga_host','FPGA IP');addNum(net,'fpga_port','端口',1);
addText(net,'scope_host','Scope IP');addNum(net,'scope_port','端口',1);
addText(net,'scope_model','仪器型号');addText(net,'scope_serial','预期序列号');

uilabel(net,'Text','实际状态');identity=uilabel(net,'Text','未查询','WordWrap','on');identity.Layout.Column=[2 4];
db=uigridlayout(dg,[2 3]);db.Padding=[0 0 0 0];db.RowHeight={30,30};button(db,'connect_fpga','连接 FPGA');button(db,'connect_scope','连接示波器');button(db,'connect_all','一键连接全部');button(db,'disconnect_fpga','断开 FPGA');button(db,'disconnect_scope','断开示波器');button(db,'status','查询 FPGA 状态');
devInfo=uitextarea(dg,'Editable','off','Value',{['固件预设 ' firmware.selected_firmware ' / 目标 PS build ' firmware.expected_build_id],'网口核对 PS 与协议；PL 文件记录见 firmware_capabilities.json。'});
cg=uigridlayout(captureTab,[4 1]);cg.RowHeight={286,110,'1x',50};
scopeForm=uigridlayout(cg,[8 4]);scopeForm.ColumnWidth={100,'1x',100,'1x'};scopeForm.RowHeight=repmat({26},1,8);scopeForm.RowSpacing=4;scopeForm.Scrollable='on';
scopeForm.RowHeight{8}=42;
uilabel(scopeForm,'Text','采集名称');captureName=uieditfield(scopeForm,'text','ValueChangedFcn',@captureNameChanged,'Placeholder','选填，例如：LFM补偿_第1组；留空自动命名');captureName.Layout.Column=[2 4];
addNum(scopeForm,'scope_range_s','时间范围 us',1e-6);addNum(scopeForm,'scope_position_s','位置 us',1e-6);
addNum(scopeForm,'scope_sample_rate_hz','采样率 GSa/s',1e9);uilabel(scopeForm,'Text','记录点数');pointsDisplay=uieditfield(scopeForm,'text','Value','AUTO（仪器自动决定）','Editable','off');
addNum(scopeForm,'scope_level_v','触发电平 V',1);addNum(scopeForm,'scope_scale_v','信号 V/div',1);
addNum(scopeForm,'scope_attenuation','衰减倍率',1);addNum(scopeForm,'scope_timeout_s','超时秒',1);
impLabel=uilabel(scopeForm,'Text','信号输入耦合');imp=uidropdown(scopeForm,'Items',strsplit(c.Config.scope_input_modes,','),'Value',c.Config.scope_impedance,'ValueChangedFcn',@changed);
uilabel(scopeForm,'Text','测量位置');plane=uidropdown(scopeForm,'Items',{'直连 DAC','机箱 RF'},'ItemsData',{'direct_dac','chassis_rf'},'Value',c.Config.scope_reference_plane,'ValueChangedFcn',@changed);
uilabel(scopeForm,'Text','触发源');triggerChannel=uidropdown(scopeForm,'Items',[cellstr(compose('CH%d',1:c.Config.scope_channel_count)) {'AUX'}],'ItemsData',[1:c.Config.scope_channel_count 0],'Value',triggerValue(c.Config),'ValueChangedFcn',@changed);
uilabel(scopeForm,'Text','触发边沿');triggerSlope=uidropdown(scopeForm,'Items',{'负沿','正沿','双沿'},'ItemsData',{'NEGative','POSitive','EITHer'},'Value',c.Config.scope_trigger_slope,'ValueChangedFcn',@changed);
captureCh2=uicheckbox(scopeForm,'Text','保存 CH2 输入触发监视','Value',c.Config.scope_capture_ch2,'ValueChangedFcn',@changed);captureCh2.Layout.Column=[1 2];
tip=uilabel(scopeForm,'Text','主信号、监视与触发源按仪器预设接线；AUX 仅用于触发。','WordWrap','on');tip.Layout.Column=[3 4];
cb=uigridlayout(cg,[3 3]);cb.Padding=[0 0 0 0];cb.RowHeight={30,30,30};button(cb,'read_scope','读取示波器实际设置');buttons.read_scope.Layout.Column=[1 3];button(cb,'apply_scope','应用采集设置');button(cb,'capture','采集一次');buttons.capture.Tooltip='读取示波器当前已有波形，不重新设置、不发起单次触发；不等同于当前FPGA配置的新采集';button(cb,'capture_output','输出并采集一次');button(cb,'save','保存原始数据');button(cb,'directory','打开数据目录');button(cb,'data_root','选择数据目录');
captureAxes=uiaxes(cg);captureStatus=uilabel(cg,'Text','本次数据：无','WordWrap','on');
ag=uigridlayout(analysisTab,[5 1]);ag.RowHeight={40,48,45,'1x',150};ab=uigridlayout(ag,[1 3]);ab.Padding=[0 0 0 0];button(ab,'analyze','分析本次数据');button(ab,'save_analysis','保存分析结果');button(ab,'analyze_save','一键分析并保存');
analysisTarget=uilabel(ag,'Text','','WordWrap','on');
analysisStatus=uilabel(ag,'Text','没有本次数据；历史结果不会自动载入。','WordWrap','on');analysisViews=uitabgroup(ag);
at1=uitab(analysisViews,'Title','轨迹');at2=uitab(analysisViews,'Title','STFT');axA=axesIn(at1);axS=axesIn(at2);metrics=uitable(ag,'ColumnName',{'指标','值'});
hg=uigridlayout(helpTab,[1 1]);help=uitextarea(hg,'Editable','off','Value',{
 '快速开始';'1. 一键自检。离线通过不代表硬件通过。';'2. FPGA上电自启动后，检查网线、IP及PS网络服务。';
 '3. 一键连接全部 → 查询状态 → 配置波形 → 生成预览 → 预加载。';'4. 采集一次：读取示波器当前已有波形，不改设置、不发触发、不操作FPGA。';'5. 输出并采集一次：示波器先武装，再启动 FPGA，结束时停止。';
 '6. 分析本次数据 → 保存分析结果。手动启动时须手动停止。';'';'仪器与接线';'设备连接 → 仪器配置，可选择预设、修改完整参数、导入或导出 JSON。';
 '主信号、采集触发和辅助监视通道均按所选预设设置；接线须与实际通道一致。';'DSOZ592A 接线配置：RF → CH1；辅助监视 → CH2（可选）；触发 → AUX 或所选模拟通道。AUX 不提供波形记录。';'外部触发源由用户独立设置，本软件不控制AWG。';'';'数据与故障';'填写采集名称；同名历史数据归档在 .previous。当前记录下载与新触发采集分开标记；失败不复用旧数据。';
 '部分脉冲只能局部分析；未设验收门限不显示质量通过。';'停止失败或网络断开时，输出状态未知；请重新连接并停止。';
 '默认 app/data/sessions；可用“选择数据目录”更改。';'每次目录包含 experiment.mat、config.json、transaction.json、operations.log，分析后追加 analysis.json 和 PNG。';
 '原始工程保留；本应用运行不依赖旧版 GUI。';'网口版无需AMD工具；迁移说明见 app/docs/NETWORK_RELEASE.md。'});
bottom=uigridlayout(outer,[2 1]);bottom.Padding=[0 0 0 0];bottom.RowHeight={28,'1x'};validationStatus=uilabel(bottom,'Text','参数检查：待检查','WordWrap','on');log=uitextarea(bottom,'Editable','off');
app=struct('Figure',f,'Controller',c,'Buttons',buttons,'Fields',fields,'Mode',mode,'Status',badges,'Tabs',right,'Axes',[axT axF axQ captureAxes axA axS],'Refresh',@refresh,'Runtime',runtime);
app.Compensation=struct('Tab',compTab,'Tabs',paramTabs,'ModelPath',qualityPath,'Channels',channelTable,'Details',modelTable,'ShowModel',@showModel,'PRI',compPri);
app.LeftTabs=paramTabs;app.Hopping=struct('Tab',hopTab,'Table',hopTable,'Regenerate',regen,'Mode',hopMode,'Codes',hopCodes,'Source',hopSource,'Frequencies',hopFrequencies);app.PreviewChoice=viewChoice;
app.ScopeControls=struct('Plane',plane,'TriggerChannel',triggerChannel,'TriggerSlope',triggerSlope,'CaptureCh2',captureCh2, ...
 'Points',pointsDisplay,'SignalScaleLabel',fieldLabels.scope_scale_v,'MonitorLabel',captureCh2,'Tip',tip);
app.OpenInstruments=@openInstrumentConfig;
app.ValidationStatus=validationStatus;app.AnalysisTarget=analysisTarget;app.CaptureName=captureName;app.FrequencyInput=frequencyInput;
f.UserData=app;c.Changed=@refresh;drafts=containers.Map();pageKind='basic';routeConfig();drafts(draftKey(pageKind,c.Config.mode))=c.Config;restoreSessionUI();paramTabs.SelectionChangedFcn=@pageChanged;sync();refresh();loadLastModel();f.Visible='on';
poller=timer('Tag','RadarLabPoller','ExecutionMode','fixedSpacing','Period',5,'BusyMode','drop','TimerFcn',@(~,~)poll());
start(poller);
catch startupError
 if isvalid(f),delete(f);end
 rethrow(startupError);
end
 function rows=channelDisplay(rows)
  rows=radarlab.ui.channelUnits(rows,'display');
 end
 function rows=channelInternal(rows)
  rows=radarlab.ui.channelUnits(rows,'internal');
 end
 function addNum(parent,key,label,scale)
  [fields.(key),fieldLabels.(key)]=radarlab.ui.numericField(parent,c.Config,key,label,scale,@changed);units.(key)=scale;
 end
 function addText(parent,key,label)
  fieldLabels.(key)=uilabel(parent,'Text',label);fields.(key)=uieditfield(parent,'text','Value',c.Config.(key),'ValueChangedFcn',@changed);units.(key)=0;
 end
 function h=axesIn(tab),g=uigridlayout(tab,[1 1]);g.Padding=[0 0 0 0];h=uiaxes(g);end
 function button(parent,key,label),buttons.(key)=uibutton(parent,'Text',label,'Tag',['Radar_' key],'ButtonPushedFcn',@(~,~)act(key));end
 function q=read()
  q=c.Config;names=fieldnames(fields);
  for j=1:numel(names),key=names{j};q.(key)=fields.(key).Value;if units.(key)~=0,q.(key)=q.(key)*units.(key);end,end
  q.h_boundary_policy='hold';
  q.scope_impedance=imp.Value;
  q.frequency_input=frequencyInput.Value;
  q.scope_reference_plane=plane.Value;
  if triggerChannel.Value==0,q.scope_trigger_source='AUX';
  else,q.scope_trigger_source='CHANNEL';q.scope_trigger_channel=triggerChannel.Value;end
  q.scope_trigger_slope=triggerSlope.Value;q.scope_capture_ch2=captureCh2.Value;
  q.nlfm_compensation=basic.UseH.Value;
  q.compensation_enabled=strcmp(pageKind,'comp') || (strcmp(q.mode,'NLFM') && strcmp(q.nlfm_model,'general') && q.nlfm_compensation);
  q.stitch_enabled=false;q.quality_file=qualityPath.Value;q.compensation_channels=channelInternal(channelTable.Data);
  if strcmp(q.mode,'HOP')
   q.amplitude=hopAmplitude.Value;q.phase_deg=hopPhase.Value;q.hop_mode=hopMode.Value;
   q.hop_custom_table=hopSource.Value;if strcmp(q.hop_mode,'random'),q.hop_custom_table=false;q.hop_point_count=firmware.hop_max_points;end
   if isempty(strtrim(hopFrequencies.Value)),q.hop_custom_hz=[];else,q.hop_custom_hz=1e9*str2double(regexp(strtrim(hopFrequencies.Value),'[,;\s]+','split'));end
   q.codes=str2double(regexp(strtrim(hopCodes.Value),'[,;\s]+','split'));

  end
 end
 function changed(src,~)
  inputError='';
  try
   if isequal(src,compPri),fields.pri_s.Value=compPri.Value;elseif isequal(src,fields.pri_s),compPri.Value=fields.pri_s.Value;end
   q=read();
   if strcmp(q.mode,'HOP') && ~q.hop_custom_table && any(arrayfun(@(h)isequal(src,h),[hopMode hopSource fields.seed fields.hop_point_count fields.hop_min_hz fields.hop_max_hz]))
    checks=radarlab.validateInputs(q,root,captureName.Value);if isempty(checks.wave),q=radarlab.regenerate(q);end
   end
   scopeEdit=any(arrayfun(@(h)isequal(src,h),[plane triggerChannel triggerSlope captureCh2 imp]));
   keys=fieldnames(fields);for j=1:numel(keys),if startsWith(keys{j},'scope_') && isequal(src,fields.(keys{j})),scopeEdit=true;end,end
   if scopeEdit,c.editScope(q);reportInput();return,end
   if any(arrayfun(@(h)isequal(src,h),[fields.stitch_start_mhz fields.stitch_stop_mhz fields.comp_rf_duration_s])) && min([q.stitch_start_mhz q.stitch_stop_mhz])*1e6>=firmware.rf_band_hz(1)
    q.comp_rf_auto=true;
   elseif isequal(src,channelTable)
    q.comp_rf_auto=false;
   end
   if strcmp(q.mode,'LFM')
    if isequal(src,fields.amplitude),q.compensation_channels(:,6)={q.amplitude};end
    if isequal(src,fields.phase_deg),q.compensation_channels(:,7)={q.phase_deg};end
    if isequal(src,channelTable)
     amps=cell2mat(q.compensation_channels(:,6));phases=cell2mat(q.compensation_channels(:,7));
     if all(amps==amps(1)),q.amplitude=amps(1);end
     if all(phases==phases(1)),q.phase_deg=phases(1);end
    end
    if strcmp(pageKind,'comp')
     if isequal(src,channelTable)
      rows=q.compensation_channels;enabled=cell2mat(rows(:,11));
      if any(enabled),q.comp_rf_duration_s=(max(cell2mat(rows(enabled,4))+cell2mat(rows(enabled,5)))-min(cell2mat(rows(enabled,5))))*1e-6;end
     end
     q=radarlab.syncLFM(q,'comp');
    else,q=radarlab.syncLFM(q,'basic');end
   end
   c.edit(q);shareLFM(q);sync();cla(axT);cla(axF);cla(axQ);summary.Value={'参数已同步；旧预览及预加载已失效。已有采集保留当时的分析参考。'};
   if isequal(src,qualityPath) && ~isempty(q.quality_file)
    try,path=radarlab.Paths.model(root,q.quality_file);modelTable.Data=waveform_config_tools('model',path);c.updateUIState(struct('last_quality_file',q.quality_file));modelErrorPath='';modelErrorMessage='';
    catch e,modelErrorPath=q.quality_file;modelErrorMessage=['H模型无效：' e.message '。请选择有效补偿MAT文件。'];end
   end
   reportInput();
  catch e,inputError=e.message;c.note(['输入未提交：' e.message]);refresh();end
 end
 function updateHopLayout()
  random=strcmp(c.Config.hop_mode,'random');custom=~random && c.Config.hop_custom_table;
  for h=[hopSourceLabel hopSource],h.Visible=onoff(~random);end
  for key={'hop_min_hz','hop_max_hz','seed'},fields.(key{1}).Visible=onoff(~custom);fieldLabels.(key{1}).Visible=onoff(~custom);end
  fields.hop_point_count.Visible=onoff(~random && ~custom);fieldLabels.hop_point_count.Visible=fields.hop_point_count.Visible;
  for h=[hopCodesLabel hopCodes],h.Visible=onoff(~random);end
  for h=[hopFrequenciesLabel hopFrequencies],h.Visible=onoff(custom);end
  regen.Visible=onoff(~custom);
  heights={24,24,24,24,24,28,28,28,42,28};if random,heights{2}=0;heights{6}=0;end
  if custom,heights{3}=0;heights{4}=0;heights{8}=0;else,heights{7}=0;end;hpg.RowHeight=heights;
  if random,hopNote.Text='等间隔256个候选频点，FPGA按种子随机选择；每次有效外部输入触发推进一跳。触发和监视通道按仪器配置接线。';
  elseif custom,hopNote.Text='码流最大索引须等于频点表长度；按填写顺序循环，重复索引允许。每次有效外部输入触发推进一跳。';
  else,hopNote.Text='范围点数N与种子自动生成1～N的随机排列，按该码流循环；每次有效外部输入触发推进一跳。';end
 end
 function captureNameChanged(~,~)
  inputError='';
  try,c.setCaptureName(captureName.Value);catch err,inputError=err.message;c.reportError(err);end
  reportInput();
 end
 function reportInput()
  refresh();c.note(validationStatus.Text);
 end
 function chooseNLFM(~,~)
  [name,folder]=uigetfile({'*.m;*.csv;*.txt','MATLAB 函数或时间–频率表'},'选择通用 NLFM 曲线');
  if isequal(name,0),return,end
  q=read();q.nlfm_input=fullfile(folder,name);q.nlfm_model='general';
  q.frequency_input='RF';q.scope_reference_plane='chassis_rf';q.compensation_enabled=q.nlfm_compensation;
  c.edit(q);inputError='';sync();refresh();
 end
 function clearNLFM(~,~)
  q=read();q.nlfm_input='';q.nlfm_model='quadratic';q.compensation_enabled=false;
  c.edit(q);inputError='';sync();refresh();
 end
 function modeChanged(~,~)
  switchDraft('basic',mode.Value);
 end
 function pageChanged(~,~)
  if paramTabs.SelectedTab==hopTab,target='hop';wanted='HOP';elseif paramTabs.SelectedTab==compTab,target='comp';wanted='LFM';else,target='basic';wanted=mode.Value;end
  switchDraft(target,wanted);
 end
 function key=draftKey(page,wave)
  key=page;if strcmp(page,'basic'),key=['basic_' wave];end
 end
 function switchDraft(target,wanted)
  previous=c.Config;shareLFM(previous);drafts(draftKey(pageKind,previous.mode))=previous;key=draftKey(target,wanted);
  try
   if isKey(drafts,key),q=drafts(key);else,q=previous;end
   % Page identity overrides stale persisted draft mode.
   q.mode=wanted;
   if strcmp(wanted,'LFM')
    if strcmp(previous.mode,'LFM'),q=copyLFM(q,previous);
    elseif isKey(drafts,'basic_LFM'),q=copyLFM(q,drafts('basic_LFM'));elseif isKey(drafts,'comp'),q=copyLFM(q,drafts('comp'));end
   end
   if strcmp(target,'hop') && strcmp(q.hop_mode,'random'),q.hop_custom_table=false;q.hop_point_count=firmware.hop_max_points;end
   q.lfm_custom_channels=strcmp(target,'comp');
   if strcmp(target,'comp'),q.compensation_enabled=true;q.h_boundary_policy='hold';end
   if ~strcmp(target,'comp')
    q.compensation_enabled=strcmp(wanted,'NLFM') && strcmp(q.nlfm_model,'general') && q.nlfm_compensation;
    q.stitch_enabled=false;
   end
   % Device settings belong to the bench, not an individual waveform draft.
   names=fieldnames(previous);for j=1:numel(names),if startsWith(names{j},'scope_')||startsWith(names{j},'fpga_'),q.(names{j})=previous.(names{j});end,end
   c.edit(q);pageKind=target;sync();cla(axT);cla(axF);cla(axQ);summary.Value={'页面已切换，原预加载失效；未向硬件发送命令。'};
   if strcmp(target,'hop'),viewChoice.Value='频率轨迹';selectView();end
  catch e,c.note(e.message);selectPage();sync();end
 end
 function q=copyLFM(q,shared)
  names={'f0_hz','f1_hz','pulse_s','pri_s','frequency_input','stitch_start_mhz','stitch_stop_mhz','comp_rf_duration_s','comp_rf_auto','amplitude','phase_deg','compensation_channels'};
  for j=1:numel(names),q.(names{j})=shared.(names{j});end
 end
 function shareLFM(q)
  if ~strcmp(q.mode,'LFM'),return,end
  for key={'basic_LFM','comp'}
   if isKey(drafts,key{1}),v=drafts(key{1});else,v=q;end
   drafts(key{1})=copyLFM(v,q);
  end
 end
 function selectPage()
  if strcmp(pageKind,'hop'),paramTabs.SelectedTab=hopTab;elseif strcmp(pageKind,'comp'),paramTabs.SelectedTab=compTab;else,paramTabs.SelectedTab=basicTab;end
 end
 function routeConfig()
  q=c.Config;
  if strcmp(q.hop_mode,'random'),q.hop_custom_table=false;q.hop_point_count=firmware.hop_max_points;end
  if strcmp(q.mode,'HOP'),pageKind='hop';elseif strcmp(q.mode,'LFM') && (q.lfm_custom_channels || q.compensation_enabled || q.stitch_enabled),pageKind='comp';else,pageKind='basic';end
  if strcmp(pageKind,'comp'),q.compensation_enabled=true;q.h_boundary_policy='hold';end
  if strcmp(q.mode,'LFM'),origin='basic';if strcmp(pageKind,'comp'),origin='comp';end;q=radarlab.syncLFM(q,origin);end
  if ~isequaln(q,c.Config),c.edit(q);end
  selectPage();
 end
 function swapSweep(~,~)
  q=read();pair=sort([q.f0_hz q.f1_hz]);if strcmp(direction.Value,'下扫'),pair=fliplr(pair);end;q.f0_hz=pair(1);q.f1_hz=pair(2);try,q=radarlab.syncLFM(q,'basic');c.edit(q);shareLFM(q);sync();catch e,c.note(e.message);end
 end
 function sync()
  compPri.Value=c.Config.pri_s*1e6;
  frequencyInput.Value=c.Config.frequency_input;
  basic.UseH.Value=c.Config.nlfm_compensation;
  basic.NLFMFile.Text='二次 NLFM';
  if ~isempty(c.Config.nlfm_input)
   [~,name,ext]=fileparts(c.Config.nlfm_input);basic.NLFMFile.Text=[name ext];
  end
  if strcmp(pageKind,'basic') && ~strcmp(c.Config.mode,'HOP'),mode.Value=c.Config.mode;end;names=fieldnames(fields);for j=1:numel(names),key=names{j};v=c.Config.(key);if units.(key)~=0,v=v/units.(key);end;fields.(key).Value=v;end
  imp.Items=strsplit(c.Config.scope_input_modes,',');imp.Value=c.Config.scope_impedance;
  triggerChannel.ItemsData=[];triggerChannel.Items=[cellstr(compose('CH%d',1:c.Config.scope_channel_count)) {'AUX'}];
  triggerChannel.ItemsData=[1:c.Config.scope_channel_count 0];
  plane.Value=c.Config.scope_reference_plane;triggerChannel.Value=triggerValue(c.Config);triggerSlope.Value=c.Config.scope_trigger_slope;captureCh2.Value=c.Config.scope_capture_ch2;
  fieldLabels.scope_scale_v.Text=sprintf('CH%d V/div',c.Config.scope_signal_channel);
  impLabel.Text=sprintf('CH%d 输入',c.Config.scope_signal_channel);
  captureCh2.Text=sprintf('保存 CH%d 辅助触发监视',c.Config.scope_monitor_channel);
  tip.Text=sprintf('信号 CH%d；触发 %s；监视 CH%d。AUX 仅触发，不保存波形。',c.Config.scope_signal_channel,radarlab.scopeTrigger(c.Config),c.Config.scope_monitor_channel);
  hopAmplitude.Value=c.Config.amplitude;hopPhase.Value=c.Config.phase_deg;
  hopSource.Value=c.Config.hop_custom_table;hopFrequencies.Value=char(strjoin(string(c.Config.hop_custom_hz/1e9),','));hopMode.Value=c.Config.hop_mode;hopCodes.Value=char(strjoin(string(c.Config.codes),','));
  qualityPath.Value=c.Config.quality_file;channelTable.Data=channelDisplay(c.Config.compensation_channels);
 end
 function refresh()
  if ~isvalid(f),return,end
  captureName.Enable=onoff(~c.Busy && ~uiBusy);
  analysisTarget.Text=sprintf('当前配置：%s，%.9g → %.9g GHz，脉宽 %.9g us，周期 %.9g us。已有数据分析仍使用采集时参数。',c.Config.mode,c.Config.f0_hz/1e9,c.Config.f1_hz/1e9,c.Config.pulse_s*1e6,c.Config.pri_s*1e6);
  if strcmp(c.Config.mode,'HOP'),analysisTarget.Text=sprintf('当前捷变频：%.9g → %.9g GHz；已有数据分析仍使用采集时频点表。',c.Config.hop_min_hz/1e9,c.Config.hop_max_hz/1e9);end
  analysisTarget.Tooltip='分析已下载的本次记录；示波器信号改变后，请重新点击采集一次。仅切换页签不会重新采集。';
  values={['FPGA: ' c.State.fpga],['Scope: ' c.State.scope],['版本: ' c.State.version],['波形: ' c.Config.mode],['配置: ' c.State.config],['输出: ' c.State.output],['采集: ' c.State.capture],['编号: ' c.CaptureId]};
  for j=1:8,badges(j).Text=values{j};badges(j).FontColor=[.4 .4 .4];if contains(values{j},{'UNKNOWN','STALE','未验证'}),badges(j).FontColor=[.65 .4 .0];elseif contains(values{j},{'ERROR','FAILED','TIMEOUT','MISMATCH'}),badges(j).FontColor=[.8 .15 .1];elseif contains(values{j},{'CONNECTED','PRELOADED','STOPPED','COMPLETE'}) && ~contains(values{j},'DISCONNECTED'),badges(j).FontColor=[.1 .5 .25];end,end
  names=fieldnames(buttons);for j=1:numel(names),key=names{j};gate=key;if ismember(key,{'analyze_save'}),gate='analyze';elseif strcmp(key,'save_analysis'),gate='save';end;buttons.(key).Enable=onoff(c.can(gate) && (~uiBusy || strcmp(key,'stop')));end
  names=fieldnames(fields);for j=1:numel(names),fields.(names{j}).Enable=onoff(c.can('edit'));end;mode.Enable=onoff(c.can('edit'));direction.Enable=mode.Enable;imp.Enable=mode.Enable;regen.Enable=mode.Enable;frequencyInput.Enable=onoff(c.can('edit') && ~uiBusy);
  for h=[plane triggerChannel triggerSlope captureCh2],h.Enable=onoff(c.can('edit_scope') && ~uiBusy);end
  hopSource.Enable=onoff(c.can('edit') && ~uiBusy);hopFrequencies.Enable=onoff(c.can('edit') && ~uiBusy && c.Config.hop_custom_table);hopMode.Enable=onoff(c.can('edit') && ~uiBusy);hopCodes.Enable=onoff(c.can('edit') && ~uiBusy && c.Config.hop_custom_table && strcmp(c.Config.hop_mode,'sequence'));
  updateHopLayout();
  hopping=strcmp(c.Config.mode,'HOP');for key={'hop_min_hz','hop_max_hz','seed'},fields.(key{1}).Enable=onoff(hopping && c.can('edit'));end
  hopAmplitude.Enable=onoff(hopping && c.can('edit') && ~uiBusy);hopPhase.Enable=hopAmplitude.Enable;
  if hopping,for key={'f0_hz','f1_hz','pulse_s','pri_s'},fields.(key{1}).Enable='off';end;direction.Enable='off';end
  if strcmp(c.Config.mode,'CW'),fields.f1_hz.Enable='off';direction.Enable='off';end
  isNLFM=strcmp(c.Config.mode,'NLFM') && ~c.Busy && ~uiBusy;
  basic.ChooseNLFM.Enable=onoff(isNLFM);basic.ClearNLFM.Enable=onoff(isNLFM);
  basic.UseH.Enable=onoff(isNLFM && strcmp(c.Config.nlfm_model,'general'));
  basic.ChooseH.Enable=basic.UseH.Enable;
  if hopping,limit.Text='按当前模式随机或码流循环；外部输入触发逐跳推进。无可编程驻留时间；表内 RF 经映射才是 DAC 频率。';else,limit.Text='CW 使用固件定时模式；NLFM 可选择自定义 RF 曲线。参数修改须重新预览和预加载。';end
  keys=fieldnames(fields);for j=1:numel(keys),if startsWith(keys{j},'scope_'),fields.(keys{j}).Enable=onoff(c.can('edit_scope') && ~uiBusy);end,end
  imp.Enable=onoff(c.can('edit_scope') && ~uiBusy);
  fields.scope_attenuation.Enable='off';fields.scope_attenuation.Tooltip='现有驱动未实现衰减设置，当前仅支持直连倍率 1；不提供无效参数。';
  fields.scope_model.Enable='off';fields.scope_model.Tooltip='在“仪器配置”中选择型号预设，或编辑同驱动型号的完整能力参数。';
  if uiBusy,keys=fieldnames(fields);for j=1:numel(keys),fields.(keys{j}).Enable='off';end;mode.Enable='off';direction.Enable='off';imp.Enable='off';regen.Enable='off';end
  compEditable=strcmp(c.Config.mode,'LFM') && c.can('edit') && ~uiBusy;
  for h=[qualityPath modelButton detailButton compPri],h.Enable=onoff(compEditable);end
  channelTable.Enable=onoff(compEditable);fields.stitch_start_mhz.Enable=onoff(compEditable);fields.stitch_stop_mhz.Enable=onoff(compEditable);
  if strcmp(c.Config.mode,'LFM') && (c.Config.compensation_enabled || c.Config.stitch_enabled)
   for key={'f0_hz','f1_hz','pulse_s','amplitude','phase_deg'},fields.(key{1}).Enable='off';end;direction.Enable='off';
   limit.Text='当前 LFM 由“LFM 拼接与补偿”页的共同目标与两路参数生成；基本页仅周期生效。';
   if c.Config.comp_rf_auto && ~c.Config.stitch_enabled,compStatus.Text='RF自动分配：预览更新两路时序；H边界自动采用端点保持。';else,compStatus.Text='手动通道时序；修改RF目标后可点按目标RF分配两路。';end
  else,compStatus.Text='进入 LFM 拼接与补偿页后启用 H 预失真，并恢复上次选择的模型。';end
  if c.Mock,badges(8).Text=['测试模拟数据 / ' c.CaptureId];badges(3).Text='版本：模拟设备 / 非真实 HELLO';end
  log.Value=c.Log(max(1,end-20):end);identity.Text=c.State.version;captureStatus.Text=['本次采集：' c.State.capture ' / ' c.CaptureId];
  if ~isempty(c.Capture)
   captureStatus.Text=sprintf('%s | %s | 实际 %.6g GSa/s / %d 点 | %s',c.Capture.source,c.State.capture,c.Capture.sample_rate_hz/1e9,numel(c.Capture.time_s),c.Capture.integrity.status);
   if isfield(c.Capture,'capture_name') && ~isempty(c.Capture.capture_name),captureStatus.Text=[c.Capture.capture_name ' | ' captureStatus.Text];end
  end
  if c.Config.scope_auto_points,pointsDisplay.Value='AUTO（仪器自动决定）';
  else,pointsDisplay.Value=sprintf('手动 %.0f 点',c.Config.scope_points);end
  pointsDisplay.Tooltip='在“仪器配置 → 示波器”中设置自动点数或手动点数；以实际回读为准。';
  if isstruct(c.ScopeReceipt) && isfield(c.ScopeReceipt,'settings') && isfield(c.ScopeReceipt.settings,'acquire_points')
   pointsDisplay.Value=sprintf('%s；最近回读 %.0f 点',pointsDisplay.Value,c.ScopeReceipt.settings.acquire_points);
  end
  if isempty(c.Capture),cla(captureAxes);end
  if isempty(c.Analysis),cla(axA);cla(axS);metrics.Data={};analysisStatus.Text='本次尚无有效分析结果。';end
  if strcmp(c.Config.mode,'HOP') && isempty(c.Compiled),hopTable.Data={};end
  issues=radarlab.validateInputs(c.Config,root,captureName.Value);
  if c.Config.compensation_enabled && ~isempty(modelErrorMessage) && strcmp(c.Config.quality_file,modelErrorPath),issues.wave{end+1}=modelErrorMessage;end
  messages=[issues.wave issues.scope issues.device issues.capture];if ~isempty(inputError),messages=[{inputError} messages];end
  if isempty(messages),validationStatus.Text='参数检查通过：已同步到软件配置；未自动下发硬件。';validationStatus.FontColor=[0 .4 .15];validationStatus.Tooltip='';
  else,validationStatus.Text=['请修改：' strjoin(messages,' / ')];validationStatus.Tooltip=strjoin(messages,newline);validationStatus.FontColor=[.75 .12 .1];end
  if ~isempty(issues.wave)||~isempty(inputError),disable({'preview','preload','start','capture_output'});end
  if ~isempty(issues.scope),disable({'apply_scope','capture_output'});end
  if ~isempty(issues.fpga),disable({'connect_fpga','connect_all','capture_output'});end
  if ~isempty(issues.scopeDevice),disable({'connect_scope','connect_all','capture_output'});end
  if ~isempty(issues.capture),disable({'capture','capture_output'});end
 end
 function disable(keys)
  for j=1:numel(keys),if isfield(buttons,keys{j}),buttons.(keys{j}).Enable='off';end,end
 end
 function act(key)
  if uiBusy && ~strcmp(key,'stop'),return,end
  if strcmp(key,'stop'),stopEpoch=stopEpoch+1;end
  actionEpoch=stopEpoch;
  previousBusy=uiBusy;uiBusy=true;finish=onCleanup(@()releaseUI(previousBusy));
  label=key;if isfield(buttons,key),label=buttons.(key).Text;end;c.note(['正在执行：' label]);drawnow;
  % STOP may run during the notice/paint before Controller owns its Busy lock.
  % Never begin the old operation after returning from that nested callback.
  if ~strcmp(key,'stop') && actionEpoch~=stopEpoch,return,end
  try
   switch key
    case 'read_scope',c.readScopeSettings();sync();
    case 'preview',c.preview();shareLFM(c.Config);sync();plotPreview();
    case 'map_comp_rf',assert(c.can('edit'),'Radar:Locked','请先停止输出');q=radarlab.syncLFM(radarlab.mapCompRF(read()),'comp');c.edit(q);shareLFM(q);sync();cla(axT);cla(axF);cla(axQ);summary.Value={sprintf('已分配两路；重复周期 %.9g us（不足总脉宽时自动增大）。未预加载；H边界自动采用端点保持。',q.pri_s*1e6)};c.note(summary.Value{1});
    case 'regenerate',q=radarlab.regenerate(read());c.edit(q);sync();c.note(sprintf('%d 个频点已确认；预览和预加载共用此表，码流按填写顺序循环。',numel(q.hop_table_hz)));
    case 'defaults',q=radarlab.defaults();q.frequency_input='RF';q.f0_hz=firmware.rf_band_hz(1);q.f1_hz=firmware.rf_band_hz(2);doc=radarlab.InstrumentConfig.capture(c.Instruments,c.Config);q=radarlab.InstrumentConfig.apply(doc,q);c.edit(q);routeConfig();sync();
    case {'saveconfig','save_default'}
     if strcmp(key,'save_default'),paths=radarlab.Paths.get(root);path=paths.user_config_file;else,[name,path]=uiputfile('*.json','保存参数');if isequal(name,0) || actionEpoch~=stopEpoch,return,end;path=fullfile(path,name);end;c.saveConfig(path);
    case 'loadconfig',paths=radarlab.Paths.get(root);[name,path]=uigetfile(fullfile(paths.presets_dir,'*.json'),'加载参数');if isequal(name,0) || actionEpoch~=stopEpoch,return,end;c.loadConfig(fullfile(path,name));routeConfig();sync();
    case 'connect_fpga',c.connectFpga();showDevices();
    case 'connect_scope',c.connectScope();showDevices();
    case 'connect_all',c.connectAll();showDevices();
    case 'disconnect_fpga',c.disconnect('fpga');
    case 'disconnect_scope',c.disconnect('scope');
    case 'status',c.pollStatus();c.note('数字状态查询结束；不代表 RF 测量通过。');
    case 'preload',c.preload();
    case 'start',c.start();
    case 'stop',c.stop();
    case 'apply_scope',c.applyScope();showActualSettings();
    case {'capture','capture_output'}
     c.setCaptureName(captureName.Value);c.capture(strcmp(key,'capture_output'));if ~isempty(c.Capture),radarlab.plotCapture(captureAxes,c.Capture);end
    case {'analyze','analyze_save'},c.analyze();plotAnalysis();if strcmp(key,'analyze_save'),saveAll();end
    case {'save','save_analysis'},saveAll();
    case 'directory',path=c.Folder;if isempty(path),path=c.DataRoot;end;if ~isfolder(path),mkdir(path);end;winopen(path);
    case 'data_root',path=uigetdir(c.DataRoot,'选择可写实验目录');if isequal(path,0) || actionEpoch~=stopEpoch,return,end;c.setDataRoot(path);paths=radarlab.Paths.get(root);c.saveConfig(paths.user_config_file);
    case 'selfcheck'
     runSelfCheck();
    case 'instruments',openInstrumentConfig();

   end
  catch err
   c.reportError(err);
   if strcmp(key,'preview'),sync();cla(axT);cla(axF);cla(axQ);summary.Value={err.message};end
   uialert(f,err.message,'操作未完成');
  end
  refresh();
 end
 function releaseUI(previous),uiBusy=previous;refresh();end
 function runSelfCheck()
  r=c.runSelfcheck();
  selfResults.Data=r.rows;selfStatus.Text=r.summary;
 end
 function plotPreview()
  cla(axT);cla(axF);cla(axQ);p=c.Compiled;plot(axT,p.preview_time_s*1e6,p.preview_voltage_v);xlabel(axT,'us');ylabel(axT,'理论幅度');title(axT,'离线理论预览（非示波器数据）');
  if isfield(p,'preview_dac_channel') && isfield(p,'rf_target') && p.rf_target,title(axT,sprintf('DAC%d首段量化波形；合成RF规律见频率轨迹',p.preview_dac_channel));end
  if numel(p.preview_time_s)>1
   n=numel(p.preview_voltage_v);v=abs(fft(p.preview_voltage_v));fs=1/median(diff(p.preview_time_s));plot(axF,(0:floor(n/2))*fs/n/1e9,20*log10(max(v(1:floor(n/2)+1),eps)/max(max(v),eps)));xlabel(axF,'预览离散采样频率 / GHz');ylabel(axF,'dB 相对值');
  end
  plot(axQ,p.reference_time_s*1e6,p.reference_frequency_hz/1e9);hold(axQ,'on');plot(axQ,p.reference_time_s*1e6,p.quantized_frequency_hz/1e9,'--');hold(axQ,'off');xlabel(axQ,'us');ylabel(axQ,'GHz');title(axQ,'理想与硬件量化轨迹');legend(axQ,{'理想','量化'});
  summary.Value=cellstr(splitlines(string(p.summary)));
  if isfield(p,'rf_target') && p.rf_target,viewChoice.Value='频率轨迹';selectView();return,end
  if strcmp(c.Config.scope_reference_plane,'chassis_rf') && ~strcmp(c.Config.mode,'HOP')
   ref=radarlab.measurementConfig(c.Config,p);
   if ref.measurement_reference_verified,summary.Value=[summary.Value;{sprintf('机箱 RF 理论参考：%.6g → %.6g GHz；按原工程混频映射，尚非实测。',ref.f0_hz/1e9,ref.f1_hz/1e9)}];
   else,summary.Value=[summary.Value;{ref.measurement_reference_note}];end
  end
  advanced=strcmp(c.Config.mode,'LFM') && (c.Config.compensation_enabled || c.Config.stitch_enabled);
  if advanced
   rows=p.settings.channels;for j=1:2,rows{j,2}=p.cfg.ch(j).start_MHz;rows{j,3}=p.cfg.ch(j).stop_MHz;end;channelTable.Data=channelDisplay(rows);
   if isfield(p,'comp_rf_reference'),title(axQ,'目标机箱RF及两路量化频率；非实测');else,title(axQ,sprintf('DAC%d 基波 DDS；H 补偿 LUT 不等于此频率轨迹',p.preview_dac_channel));end
   title(axT,sprintf('DAC%d 量化编译波形（含启用的补偿；非实测）',p.preview_dac_channel));
  elseif strcmp(c.Config.mode,'NLFM') && strcmp(c.Config.nlfm_model,'general')
   viewChoice.Value='频率轨迹';selectView();
  elseif ismember(c.Config.mode,{'LFM','NLFM'}),summary.Value=[summary.Value;{sprintf('设定带宽 %.6g GHz；LFM 斜率 %.6g GHz/us；幅度为数字归一化量。',abs(c.Config.f1_hz-c.Config.f0_hz)/1e9,(c.Config.f1_hz-c.Config.f0_hz)/c.Config.pulse_s/1e15)}];end
  if strcmp(c.Config.mode,'HOP'),displayTable=p.hop_table;for column={'TargetRF_Hz','ActualRF_Hz','ActualDAC_Hz'},key=column{1};displayTable.(key)=displayTable.(key)/1e9;displayTable.Properties.VariableNames{strcmp(displayTable.Properties.VariableNames,key)}=strrep(key,'_Hz','_GHz');end;hopTable.Data=displayTable;xlabel(axQ,'外部输入触发序号');plot(axQ,1:256,p.quantized_frequency_hz/1e9);title(axQ,'每次有效外触发对应机箱RF频率（两路自动选择）');viewChoice.Value='频率轨迹';selectView();title(axT,'驻留时间由外部输入触发决定，未生成伪时域');title(axF,'未定义触发时间，不生成伪频谱');end
 end
 function plotAnalysis()
  a=c.Analysis;
  for ax=[axA axS],cla(ax,'reset');end
  label=c.Capture.source;if isfield(c.Capture,'capture_name'),label=[c.Capture.capture_name ' / ' label];end
  analysisStatus.Text=sprintf('%s / %s / %d点 / %.6g～%.6g us',char(a.status),label,numel(c.Capture.time_s),c.Capture.time_s(1)*1e6,c.Capture.time_s(end)*1e6);
  analysisStatus.Tooltip=strjoin(a.warnings,newline);
  if isfield(a.parameters,'reference_mismatch') && a.parameters.reference_mismatch,analysisStatus.Text=['实测记录与配置不一致：请在示波器重新采集后再下载。' newline analysisStatus.Text];end
  if isfield(a,'spectrum_frequency_hz') && ~isempty(a.spectrum_frequency_hz),plot(axA,a.spectrum_frequency_hz/1e9,a.spectrum_db);xlabel(axA,'GHz');ylabel(axA,'dBc');if isfield(a.parameters,'analysis_band_hz'),xlim(axA,a.parameters.analysis_band_hz/1e9);end
  elseif isfield(a,'time_s'),plot(axA,a.time_s*1e6,a.frequency_hz/1e9,'DisplayName','实测轨迹');hold(axA,'on');if isfield(a,'ideal_hz'),plot(axA,a.time_s*1e6,a.ideal_hz/1e9,'--','DisplayName','配置参考');end;if isfield(a,'fit_hz'),plot(axA,a.time_s*1e6,a.fit_hz/1e9,':','DisplayName','实测拟合');end;hold(axA,'off');xlabel(axA,'us');ylabel(axA,'GHz');legend(axA,'show');title(axA,'采集数据频率轨迹');end
  if isfield(a,'stft_db') && ~isempty(a.stft_db),radarlab.plotSTFT(axS,a);end
  metrics.Data=radarlab.qualityRows(a);
 end
 function saveAll()
  c.saveEvidence();if isempty(c.Capture),return,end
  exportgraphics(captureAxes,fullfile(c.Folder,'capture.png'));
  if ~isempty(c.Analysis),exportgraphics(axA,fullfile(c.Folder,'analysis.png'));exportgraphics(axS,fullfile(c.Folder,'stft.png'));end
 end
 function showActualSettings()
  r=c.LastReceipt;
  if isfield(r,'settings'),devInfo.Value=cellstr(splitlines(string(jsonencode(r.settings,PrettyPrint=true))));end
  captureStatus.Text='设置已回读；实际设置记录显示在设备连接页。最终采样率以本次波形 preamble 为准。';
 end
 function showDevices()
  lines={['FPGA ' c.Config.fpga_host ':' num2str(c.Config.fpga_port) ' / ' c.State.version];['固件预设 ' firmware.selected_firmware ' / 目标 PS build ' firmware.expected_build_id]};
  if isstruct(c.ScopeReceipt)
   if isfield(c.ScopeReceipt,'identity'),lines{end+1}=['实际示波器身份：' char(string(c.ScopeReceipt.identity))];
   elseif isfield(c.ScopeReceipt,'idn'),lines{end+1}=['实际示波器身份：' c.ScopeReceipt.idn];end
   if isfield(c.ScopeReceipt,'bandwidth')
    if c.ScopeReceipt.bandwidth.verified
     lines{end+1}=sprintf('CH%d 带宽回读：%.6g GHz。',c.Config.scope_signal_channel,c.ScopeReceipt.bandwidth.effective_hz/1e9);
    else
     lines{end+1}=sprintf('CH%d 型号带宽上限：%.6g GHz；实际带宽未验证。',c.Config.scope_signal_channel,c.ScopeReceipt.bandwidth.effective_hz/1e9);
    end
   end
  end
  if c.Mock,lines{end+1}='上述均为测试模拟设备，非真实硬件身份。';end
  devInfo.Value=lines;
 end
 function chooseModel()
  if ~c.can('edit') || uiBusy,return,end
  paths=radarlab.Paths.get(root);[name,folder]=uigetfile(fullfile(paths.models_dir,'*.mat'),'选择当前链路的 H 补偿模型');if isequal(name,0),return,end
  try
   source=fullfile(folder,name);waveform_config_tools('model',source);
   file=fopen(source,'rb');assert(file>=0);cleanup=onCleanup(@()fclose(file));hash=lower(sha256_hex_compat(fread(file,inf,'*uint8')));clear cleanup;
   paths=radarlab.Paths.get(root);dest=paths.models_dir;if ~isfolder(dest),mkdir(dest);end
   relative=['@models/' hash '.mat'];target=radarlab.Paths.model(root,relative);if ~isfile(target),copyfile(source,target);end
   inputError='';modelErrorPath='';modelErrorMessage='';q=read();q.quality_file=relative;c.updateUIState(struct('last_quality_file',relative));c.edit(q);sync();cla(axT);cla(axF);cla(axQ);summary.Value={'补偿模型已修改，旧预览及预加载已失效。'};showModel();
  catch e,c.note(e.message);uialert(f,e.message,'模型未载入');end
 end
 function loadLastModel()
  if isempty(qualityPath.Value),return,end
  try
   path=radarlab.Paths.model(root,qualityPath.Value);
   modelTable.Data=waveform_config_tools('model',path);c.updateUIState(struct('last_quality_file',qualityPath.Value));
   c.note('已自动加载上次 H 模型（本地校验完成；未预加载 FPGA）。');
  catch e,modelErrorPath=qualityPath.Value;modelErrorMessage=['上次 H 模型加载失败：' e.message];modelTable.Data={'加载失败',e.message};c.note(modelErrorMessage);end
 end
 function showModel()
  try
   path=radarlab.Paths.model(root,qualityPath.Value);
   modelTable.Data=waveform_config_tools('model',path);viewChoice.Value='H 模型详情';selectView();
  catch e,modelTable.Data={'错误',e.message};c.note(e.message);end
 end
 function selectView()
  for j=1:numel(viewPanels),viewPanels(j).Visible=onoff(strcmp(viewChoice.Value,viewChoice.Items{j}));end
 end
 function showHopTable()
  viewChoice.Value='256 条目';selectView();
 end
 function view=openInstrumentConfig()
  assert(c.can('instruments'),'Radar:Locked','请先停止输出并等待当前操作结束。');
  instrumentEditor=radarlab.ui.instrumentDialog(c,@instrumentsApplied);
  view=instrumentEditor;
 end
 function instrumentsApplied()
  inputError='';sync();showDevices();refresh();
 end
 function restoreSessionUI()
  ui=c.SavedUI;captureName.Value=c.CaptureName;
  if isfield(ui,'drafts') && isstruct(ui.drafts)
   keys=fieldnames(ui.drafts);
   for j=1:numel(keys)
    try,v=radarlab.upgradeConfig(ui.drafts.(keys{j}));v.stitch_enabled=false;v.scope_model=c.Config.scope_model;v.scope_serial=c.Config.scope_serial;v.quality_file=c.Config.quality_file;
     if strcmp(keys{j},'hop'),v.mode='HOP';v.compensation_enabled=false;v.lfm_custom_channels=false;elseif strcmp(keys{j},'comp'),v.mode='LFM';v.compensation_enabled=true;v.lfm_custom_channels=true;elseif startsWith(keys{j},'basic_'),v.mode=extractAfter(keys{j},'basic_');v.compensation_enabled=false;v.lfm_custom_channels=false;end
     drafts(keys{j})=v;catch err,c.note(['草稿恢复失败：' keys{j} ' / ' err.message]);end
   end
  end
  % Active config wins over its saved draft. No device state is restored.
  drafts(draftKey(pageKind,c.Config.mode))=c.Config;
  if isfield(ui,'preview_view') && ismember(ui.preview_view,viewChoice.Items),viewChoice.Value=ui.preview_view;selectView();end
  if isfield(ui,'right_tab')
   for tab=reshape(right.Children,1,[]),if strcmp(tab.Title,ui.right_tab),right.SelectedTab=tab;break,end,end
  end
 end
 function saveSessionUI()
  q=read();drafts(draftKey(pageKind,q.mode))=q;stored=struct();keys=drafts.keys;
  for j=1:numel(keys),stored.(keys{j})=drafts(keys{j});end
  ui=struct('capture_name',captureName.Value,'drafts',stored,'preview_view',viewChoice.Value,'right_tab',right.SelectedTab.Title);
  ui.last_quality_file=qualityPath.Value;if isempty(ui.last_quality_file) && isfield(c.SavedUI,'last_quality_file') && ~isempty(c.SavedUI.last_quality_file),ui.last_quality_file=c.SavedUI.last_quality_file;end
  c.saveSession(q,ui);
 end
 function closeWindow(~,~)
  if c.Busy || uiBusy,uialert(f,'操作尚在执行；可先点击停止输出终结采集。','操作进行中');return,end
  if ~strcmp(c.State.output,'STOPPED') && c.EverHardwareContact
   answer=uiconfirm(f,'输出可能仍在运行。关闭窗口不会使硬件自动停止。','关闭前检查','Options',{'先停止','仍然关闭','取消'},'DefaultOption',3,'CancelOption',3);
   if strcmp(answer,'取消'),return,end
   if strcmp(answer,'先停止'),c.stop();if ~strcmp(c.State.output,'STOPPED'),return,end,end
  end
  try,saveSessionUI();catch err,c.note(['自动保存失败：' err.message]);uialert(f,['设置未保存，窗口保留：' err.message],'自动保存失败');return,end
  delete(f);
 end
 function poll()
  if isvalid(f) && ~c.Mock && ~c.Busy && ~uiBusy && strcmp(c.State.fpga,'CONNECTED')
   c.pollStatus();
  end
 end
 function disposeApplication()
  c.Changed=[];
  if ~isempty(instrumentEditor) && isvalid(instrumentEditor.Figure),delete(instrumentEditor.Figure);end
  if ~isempty(poller) && isvalid(poller)
   try,stop(poller);catch err,warning('Radar:Cleanup','轮询停止失败：%s',err.message);end
   try,delete(poller);catch err,warning('Radar:Cleanup','轮询清理失败：%s',err.message);end
  end
  try,c.Driver.close();catch err,warning('Radar:Cleanup','设备连接清理失败：%s',err.message);end
 end
end
function [fields,labels,units]=pageFields(pages)
% Initialization indices must stay out of the nested callback workspace.
fields=struct();labels=struct();units=struct();
for k=1:numel(pages)
 page=pages{k};names=fieldnames(page.Fields);
 for j=1:numel(names)
  key=names{j};fields.(key)=page.Fields.(key);labels.(key)=page.Labels.(key);units.(key)=page.Units.(key);
 end
end
end

function value=triggerValue(config)
value=config.scope_trigger_channel;
if strcmpi(config.scope_trigger_source,'AUX'),value=0;end
end
function s=onoff(yes),if yes,s='on';else,s='off';end,end
function yes=sameFolder(left,right)
[okLeft,leftInfo]=fileattrib(left);[okRight,rightInfo]=fileattrib(right);
if okLeft,left=leftInfo.Name;end
if okRight,right=rightInfo.Name;end
if ispc,yes=strcmpi(left,right);else,yes=strcmp(left,right);end
end
