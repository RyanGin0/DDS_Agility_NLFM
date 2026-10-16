function app = waveform_advanced_panel(workspaceRoot)
%WAVEFORM_ADVANCED_PANEL Editable waveform and CW hop controls; opening never connects to a device.
if nargin<1,workspaceRoot=fileparts(fileparts(mfilename('fullpath')));end
panelRevision='WAVEFORM_CONTROL_PANEL_20261016';
existing=findall(groot,'Type','figure','Tag','DDSLabControl');
if ~isempty(existing)
    app=existing(1).UserData;
    assert(isstruct(app) && isfield(app,'Revision') && strcmp(app.Revision,panelRevision), ...
        'DDSPanel:ReopenRequired','当前打开的是旧版面板。先保存本地配置，关闭旧面板，再重新运行 demo_waveform_control.m；不会自动关闭或停波。');
    figure(app.Figure);return
end
s=waveform_config('defaults','nlfm');lastResult=[];busy=false;
loadedCfg=[];lastStatus=[];snapshots={};timings=struct([]);attachments={};fullLog={};scopeResult=[];scopeHistory={};
currentMode='nlfm';modeCache=containers.Map('KeyType','char','ValueType','any');capturePaths={};
previewCfg=[];statusEndpoint='';uncertain=false;syncing=false;
editorOwner=[];editorValues={};previewError='';
colors=struct('bg',[.95 .96 .98],'ink',[.12 .18 .27],'blue',[.13 .38 .72], ...
    'muted',[.38 .43 .51],'red',[.72 .16 .20],'green',[.14 .48 .32]);
f=uifigure('Name','DDS 实验控制 — CW / LFM / 二次 NLFM', ...
    'Tag','DDSLabControl','Position',[50 50 1300 860]);
screen=get(groot,'ScreenSize');
f.Position=[screen(1)+30 screen(2)+40 min(1300,screen(3)-60) min(860,screen(4)-80)];
f.Color=colors.bg;
layout=uigridlayout(f,[3 1]);layout.RowHeight={46,'1x',32};layout.BackgroundColor=colors.bg;
header=uigridlayout(layout,[1 5]);header.ColumnWidth={'1x',170,195,110,140};header.Padding=[6 0 6 0];
uilabel(header,'Text','DDS  /  双通道信号发生器','FontSize',19,'FontWeight','bold','FontColor',colors.ink);
deviceBadge=uilabel(header,'Text','未连接 / 未查询','FontColor',colors.muted);
outputBadge=uilabel(header,'Text','输出未知','FontWeight','bold','FontColor',colors.muted);
uibutton(header,'Text','设备 / 连接','ButtonPushedFcn',@(~,~)showDevice);
globalStop=uibutton(header,'Text','停止输出','FontWeight','bold','BackgroundColor',colors.red, ...
    'FontColor',[1 1 1],'ButtonPushedFcn',@(~,~)execute('stop'));
tabs=uitabgroup(layout);
controlPage=uitab(tabs,'Title','① 实验控制 · 波形 / 设备 / 采集');
analysisPage=uitab(tabs,'Title','② 数据分析 · 对照 / 结果 / 导出');
controlLayout=uigridlayout(controlPage,[2 1]);controlLayout.RowHeight={34,'1x'};
uilabel(controlLayout,'Text','实验控制：设置波形 → 连接设备 → 采集数据','FontSize',18,'FontWeight','bold','FontColor',colors.blue);
controlTabs=uitabgroup(controlLayout);
wavePage=uitab(controlTabs,'Title','波形控制');deviceTab=uitab(controlTabs,'Title','设备连接');scopeTab=uitab(controlTabs,'Title','波形采集');
waveTabs=uitabgroup(wavePage);signalTab=uitab(waveTabs,'Title','信号产生');qualityTab=uitab(waveTabs,'Title','LFM 拼接与补偿');fileTab=uitab(waveTabs,'Title','配置保存 / 读取');
cwTab=uitab(waveTabs,'Title','多频点 CW 捷变频');
analysisLayout=uigridlayout(analysisPage,[2 1]);analysisLayout.RowHeight={34,'1x'};
uilabel(analysisLayout,'Text','数据分析：检查状态与参数、补偿模型及实验结果','FontSize',18,'FontWeight','bold','FontColor',colors.ink);
analysisTabs=uitabgroup(analysisLayout);compareTab=uitab(analysisTabs,'Title','状态与参数');resultTab=uitab(analysisTabs,'Title','捷变频结果');modelTab=uitab(analysisTabs,'Title','补偿模型详情');exportTab=uitab(analysisTabs,'Title','实测报告与导出');
exportGrid=uigridlayout(exportTab,[4 1]);exportGrid.RowHeight={44,64,44,'1x'};
uibutton(exportGrid,'Text','导出当前实验结果…','ButtonPushedFcn',@exportDialog);
uilabel(exportGrid,'Text','本轮 LFM：两路各500 us，总长1 ms；主段幅相补偿有效，端点和14.8 GHz接缝尚未通过无缝验收。','WordWrap','on');
uibutton(exportGrid,'Text','查看 LFM 使用说明','ButtonPushedFcn',@(~,~)openLfmReport);
reportViewer=uitextarea(exportGrid,'Editable','off','Value',{'板内触发计数不等于示波器实测延迟。历史实测报告与当前设备状态分别查看，不把旧结果当作新采集。'});
signalGrid=uigridlayout(signalTab,[3 1]);signalGrid.RowHeight={44,'1x',90};signalGrid.BackgroundColor=colors.bg;
top=uigridlayout(signalGrid,[1 7]);top.ColumnWidth={70,230,85,100,100,'1x',120};top.Padding=[4 0 4 0];
uilabel(top,'Text','实验模式');
mode=uidropdown(top,'Items',{'独立 CW / LFM / 二次 NLFM','LFM 质量与拼接'}, ...
    'ItemsData',{'nlfm','lfm'},'Value','nlfm','ValueChangedFcn',@changeMode);
uilabel(top,'Text','PRI / us');pri=uieditfield(top,'numeric','Value',s.pri_us,'Limits',[.0025 1000],'ValueChangedFcn',@edited);
repetition=uilabel(top,'Text','1 kHz','FontColor',colors.muted);
draftBadge=uilabel(top,'Text','待预览','FontColor',colors.blue,'FontWeight','bold');
refreshButton=uibutton(top,'Text','刷新状态','ButtonPushedFcn',@(~,~)execute('status'));
body=uigridlayout(signalGrid,[1 2]);body.ColumnWidth={390,'1x'};body.Padding=[0 0 0 0];body.BackgroundColor=colors.bg;
left=uigridlayout(body,[2 1]);left.RowHeight={350,155};left.Scrollable='on';left.Padding=[0 0 0 0];left.BackgroundColor=colors.bg;
editorPanel=uipanel(left,'Title','波形参数 · 本地编辑','BackgroundColor',[1 1 1],'FontWeight','bold');
eg=uigridlayout(editorPanel,[5 1]);eg.RowHeight={32,32,'1x',24,36};eg.RowSpacing=6;eg.Padding=[10 8 10 8];eg.BackgroundColor=[1 1 1];
select=uigridlayout(eg,[1 2]);select.ColumnWidth={55,'1x'};select.Padding=[0 0 0 0];
uilabel(select,'Text','通道');editChannel=uidropdown(select,'Items',{'CH0','CH1'},'ItemsData',[1 2],'Value',1,'ValueChangedFcn',@selectEditor);
kindGrid=uigridlayout(eg,[1 3]);kindGrid.Padding=[0 0 0 0];kindButtons=gobjects(1,3);kinds={'CW','LFM','NLFM'};
for k=1:3
    kind=kinds{k};kindButtons(k)=uibutton(kindGrid,'state','Text',kind,'ValueChangedFcn',@(~,~)chooseKind(kind));
end
parameterTabs=uitabgroup(eg);basicTab=uitab(parameterTabs,'Title','基本参数');fineTab=uitab(parameterTabs,'Title','时序与细调');
basic=uigridlayout(basicTab,[3 4]);basic.RowHeight={36,36,36};basic.RowSpacing=6;basic.Padding=[10 8 10 8];basic.ColumnWidth={68,'1x',68,'1x'};basic.BackgroundColor=[1 1 1];
firstLabel=uilabel(basic,'Text','起频 MHz');
firstField=uieditfield(basic,'numeric','Value',100,'ValueChangedFcn',@(src,~)editCell(2,src.Value));
lastLabel=uilabel(basic,'Text','止频 MHz');
lastField=uieditfield(basic,'numeric','Value',900,'ValueChangedFcn',@(src,~)editCell(3,src.Value));
uilabel(basic,'Text','长度 us');
widthField=uieditfield(basic,'numeric','Value',500,'Limits',[eps 500],'ValueChangedFcn',@(src,~)editCell(4,src.Value));
uilabel(basic,'Text','起点 us');
delayField=uieditfield(basic,'numeric','Value',0,'ValueChangedFcn',@(src,~)editCell(5,src.Value));
uilabel(basic,'Text','幅度 0…1');
amplitudeField=uieditfield(basic,'numeric','Value',.7,'Limits',[0 1],'ValueChangedFcn',@(src,~)editCell(6,src.Value));
uilabel(basic,'Text','初相位 °');
phaseField=uieditfield(basic,'numeric','Value',0,'ValueChangedFcn',@(src,~)editCell(7,src.Value));
fine=uigridlayout(fineTab,[3 4]);fine.RowHeight={36,36,'1x'};fine.RowSpacing=6;fine.ColumnWidth={68,'1x',68,'1x'};fine.BackgroundColor=[1 1 1];
uilabel(fine,'Text','提前 ps');
advanceField=uieditfield(fine,'numeric','Value',0,'ValueChangedFcn',@(src,~)editCell(8,src.Value));
uilabel(fine,'Text','修相位 °');
trimField=uieditfield(fine,'numeric','Value',0,'ValueChangedFcn',@(src,~)editCell(9,src.Value));
uilabel(fine,'Text','Nyquist');
zoneField=uidropdown(fine,'Items',{'第一区','第二区'},'ItemsData',[1 2],'Value',1,'ValueChangedFcn',@changeZone);
sampleNote=uilabel(fine,'Text','Ts = 156.25 ps','FontColor',colors.muted);sampleNote.Layout.Column=[3 4];
fineNote=uilabel(fine,'Text','正提前量使该路提前；粗细补偿自动分解。','WordWrap','on','VerticalAlignment','top','FontColor',colors.muted);fineNote.Layout.Column=[1 4];
enableField=uicheckbox(eg,'Text','将此通道加入输出计划','Value',true,'ValueChangedFcn',@(src,~)editCell(11,src.Value));
editorNote=uilabel(eg,'Text','参数只在本地编辑。预装后才会传给 FPGA。','WordWrap','on','FontColor',colors.muted);
fileGrid=uigridlayout(fileTab,[4 1]);fileGrid.RowHeight={50,65,44,'1x'};
files=uigridlayout(fileGrid,[1 3]);files.ColumnWidth={180,180,200};
uibutton(files,'Text','保存配置…','ButtonPushedFcn',@saveDialog);
uibutton(files,'Text','读取配置…','ButtonPushedFcn',@loadDialog);
uibutton(files,'Text','加载机箱 1ms LFM 示例','ButtonPushedFcn',@loadBenchLfm);
uilabel(fileGrid,'Text','保存 / 读取 MAT 或 JSON 配置。读取仅更新本地参数，不连接设备、不预装、不出波。实验结果及仪器数据 / PNG 的导出位于“数据分析 → 实测报告与导出”。','WordWrap','on');
uibutton(fileGrid,'Text','恢复本模式示例','ButtonPushedFcn',@resetMode);
uilabel(fileGrid,'Text','切换通道保留参数，不触发硬件切换。各模式保留本会话编辑。配置读取后重新预览、预装；设备页可选连接核对，也可由预装操作自动核对。','WordWrap','on','VerticalAlignment','top');
workflowGrid=uigridlayout(signalGrid,[2 1]);workflowGrid.RowHeight={42,28};workflowGrid.Padding=[0 2 0 0];workflowGrid.Layout.Row=3;
actions=uigridlayout(workflowGrid,[1 4]);actions.ColumnWidth=repmat({'1x'},1,4);actions.Padding=[0 0 0 0];
labels={'1  预览波形','2  预装到 FPGA','3  开始输出','停止输出'};
ops={'offline','load','start','stop'};buttons=gobjects(1,6);
for k=1:4
    op=ops{k};buttons(k)=uibutton(actions,'Text',labels{k},'ButtonPushedFcn',@(~,~)execute(op));
end
buttons(4).BackgroundColor=colors.red;buttons(4).FontColor=[1 1 1];
nextStep=uilabel(workflowGrid,'Text','编辑参数后，点击“1 预览波形”。','FontColor',colors.muted);
waveTab=uipanel(left,'Title','实验设置','BackgroundColor',[1 1 1]);waveTab.Layout.Row=2;
wg=uigridlayout(waveTab,[2 1]);wg.RowHeight={'1x',32};
waveNote=uilabel(wg,'Text','每通道最长 500 us。两路共用 PRI，可独立设置起点。','WordWrap','on','VerticalAlignment','top');
qualityLink=uibutton(wg,'Text','打开 LFM 拼接与补偿设置','ButtonPushedFcn',@(~,~)showQuality);
right=uigridlayout(body,[3 1]);right.RowHeight={64,'1x','1x'};right.Padding=[0 0 0 0];right.BackgroundColor=[1 1 1];
summaryGrid=uigridlayout(right,[1 2]);summaryGrid.Padding=[12 0 12 0];
summary0=uilabel(summaryGrid,'Text','CH0','WordWrap','on','FontWeight','bold','FontColor',colors.blue);
summary1=uilabel(summaryGrid,'Text','CH1','WordWrap','on','FontWeight','bold','FontColor',[.80 .38 .11]);
frequencyAxes=uiaxes(right);title(frequencyAxes,'频率轨迹 · 尚未预览');xlabel(frequencyAxes,'时间 / us');ylabel(frequencyAxes,'MHz');
envelopeAxes=uiaxes(right);title(envelopeAxes,'数字幅度包络 · 尚未预览');xlabel(envelopeAxes,'时间 / us');ylabel(envelopeAxes,'幅度比例');
columns={'类型','起频 MHz','止频 MHz','长度 us','起点 us','幅度 0..1','初相位 °','提前 ps','相位修调 °','Nyquist','启用'};
formats={{'CW','LFM','NLFM'},'numeric','numeric','numeric','numeric','numeric','numeric','numeric','numeric','numeric','logical'};
% Retain the original row data/config format; full tables are secondary.
detailTabs=uitabgroup(compareTab);
diagnosticsTab=uitab(detailTabs,'Title','状态与对照');allParametersTab=uitab(detailTabs,'Title','完整参数表');
allGrid=uigridlayout(allParametersTab,[2 1]);allGrid.RowHeight={40,'1x'};
uilabel(allGrid,'Text','首页按所选通道编辑。完整表格保留原格式，CW 自动保持起止频率相同。','WordWrap','on');
wave=uitable(allGrid,'Data',s.channels,'ColumnName',columns,'ColumnFormat',formats, ...
    'ColumnEditable',true(1,11),'RowName',{'CH0','CH1'},'CellEditCallback',@tableEdited);
wave.ColumnWidth={65,105,105,85,85,90,90,90,100,75,65};
qg=uigridlayout(qualityTab,[8 2]);qg.RowHeight={32,32,32,40,32,32,32,'1x'};qg.ColumnWidth={185,'1x'};
stitch=uicheckbox(qg,'Text','启用相干渐变拼接','Value',false,'ValueChangedFcn',@edited);
uilabel(qg,'Text','拼接或预失真开启时，两路频率由共同 RF 目标自动计算，表格中变为只读。');
uilabel(qg,'Text','共同目标起频 MHz');startMHz=uieditfield(qg,'numeric','Value',100,'ValueChangedFcn',@edited);
uilabel(qg,'Text','共同目标止频 MHz');stopMHz=uieditfield(qg,'numeric','Value',900,'ValueChangedFcn',@edited);
uilabel(qg,'Text','接缝与重叠');seamNote=uilabel(qg,'Text','在“信号产生”设置两路起点和长度；两路窗口必须重叠。');
comp=uicheckbox(qg,'Text','启用 H 模型预失真','Value',false,'ValueChangedFcn',@edited);
uilabel(qg,'Text','需要真实模型 MAT；包含 quality 或 cfg.quality，不会自动使用理想模型。');
modelButton=uibutton(qg,'Text','选择补偿 MAT…','ButtonPushedFcn',@chooseModel);
qualityFile=uieditfield(qg,'text','Value','','ValueChangedFcn',@modelChanged);
uilabel(qg,'Text','参考面与映射');
uilabel(qg,'Text','无 H 模型时沿用既有声明 DAC 参考面；有模型时使用其 mapping。');
uibutton(qg,'Text','查看 / 刷新模型详情','ButtonPushedFcn',@(~,~)showModel);
uilabel(qg,'Text','模型声明不等于已测量或已生效；H 延时策略随模型一起显示。');
modelGrid=uigridlayout(modelTab,[1 1]);
modelTable=uitable(modelGrid,'Data',{'状态','未选择 H 模型'},'ColumnName',{'属性','模型详情'}, ...
    'ColumnWidth',{220,'auto'},'RowName',{});modelTable.Layout.Column=1;
deviceTabs=uitabgroup(deviceTab);connectionPage=uitab(deviceTabs,'Title','连接与固件');scopeSetupPage=uitab(deviceTabs,'Title','示波器设置 / 主动采集');
dg=uigridlayout(connectionPage,[9 4]);dg.RowHeight={36,40,36,36,36,36,40,68,'1x'};dg.ColumnWidth={110,'1x',160,'1x'};
uilabel(dg,'Text','FPGA IP');host=uieditfield(dg,'text','Value',s.fpga_host,'ValueChangedFcn',@endpointChanged);
uilabel(dg,'Text','TCP 端口');port=uieditfield(dg,'numeric','Value',5001,'RoundFractionalValues','on','Limits',[1 65535],'ValueChangedFcn',@endpointChanged);
buttons(5)=uibutton(dg,'Text','连接 FPGA / 核对','ButtonPushedFcn',@(~,~)execute('connect'));
buttons(6)=uibutton(dg,'Text','查询 FPGA 状态','ButtonPushedFcn',@(~,~)execute('status'));
uilabel(dg,'Text','连接只核对固件与状态，不自动出波。');uilabel(dg,'Text','打开面板不连接任何设备。');
uilabel(dg,'Text','示波器 IP');scopeHost=uieditfield(dg,'text','Value',s.scope_host);
uilabel(dg,'Text','示波器型号');scopeModel=uidropdown(dg,'Items',{'EXR258A','UXR0134A'},'Value',s.scope_model,'ValueChangedFcn',@scopeModelChanged);
uibutton(dg,'Text','连接示波器','ButtonPushedFcn',@(~,~)execute('scope_connect'));
uibutton(dg,'Text','读取已有采集','ButtonPushedFcn',@(~,~)execute('capture'));
uibutton(dg,'Text','查询 FPGA 能力','ButtonPushedFcn',@(~,~)execute('getcaps'));
uilabel(dg,'Text','读取采集不会启动示波器采集。');
uilabel(dg,'Text','AWG IP');awgHost=uieditfield(dg,'text','Value',s.awg_host);
uilabel(dg,'Text','M8195A / VXI-11 inst0');uilabel(dg,'Text','地址用于台架记录；本页不启停 AWG。');
uibutton(dg,'Text','JTAG 目标发现','ButtonPushedFcn',@(~,~)execute('inventory'));
uibutton(dg,'Text','JTAG 冷启动','ButtonPushedFcn',@(~,~)execute('boot'));
initJournal=uicheckbox(dg,'Text','首次 boot 初始化记录','Value',false);
uilabel(dg,'Text','已有记录时不得勾选；boot 后不自动出波。');
identity=uilabel(dg,'Text','ABI00030003；出波前核对真实匹配 build ID。');identity.Layout.Column=[1 4];
benchNote=uilabel(dg,'Text','当前接线：CH1=合路 RF；CH2=AWG DATA1 互补触发（负沿）；CH3=100 MHz；CH4=FPGA DAC 标记。FPGA 10 MHz→AWG 外参；AWG CH2 100 MHz→微波源，REF CLK OUT→示波器。电脑有线 IP=192.168.1.4，勿与 AWG 重复。','WordWrap','on');benchNote.Layout.Column=[1 4];
help=uilabel(dg,'Text','首页按“预览 → 预装 → 开始输出”操作。编辑与确认预装不一致时，启动禁用；STOP 和状态查询独立可用。', ...
    'WordWrap','on');help.Layout.Column=[1 4];
cg=uigridlayout(diagnosticsTab,[5 1]);cg.RowHeight={44,72,42,'1x',130};
statusActions=uigridlayout(cg,[1 2]);statusActions.ColumnWidth={200,200};
uibutton(statusActions,'Text','查询 FPGA 状态','ButtonPushedFcn',@(~,~)execute('status'));
uibutton(statusActions,'Text','停止输出','ButtonPushedFcn',@(~,~)execute('stop'));
statusTable=uitable(cg,'ColumnName',{'连接 / 状态时间','命令接收','预装','生效 / 输出','通道配置','FAULT / 通道'}, ...
    'RowName',{},'Data',{'未连接','未知','未知','未知','未知','未知'},'ColumnWidth',{'auto',100,95,130,160,230});
compareNote=uilabel(cg,'Text','已知参数来自本 MATLAB 会话中已确认预装的配置；不是对 PL 所有参数的反向读回。','WordWrap','on');
compareTable=uitable(cg,'ColumnName',{'参数','当前编辑','确认预装','对照'},'RowName',{},'ColumnWidth',{240,210,310,90});
log=uitextarea(cg,'Editable','off','Value',{'等待操作。预览为离线命令轨迹，不是实测 DAC 或 RF 波形。'});
rg=uigridlayout(resultTab,[3 1]);rg.RowHeight={48,'1x',40};
uilabel(rg,'Text','查询 FPGA 状态后更新。只报告 2.5 ns 数字字边界；同步后输入沿不是外部引脚沿，RF 延迟及旧末样点精确间距未测量。','WordWrap','on');
timingTable=uitable(rg,'ColumnName',{'操作','有效','接收→新字 ns','同步沿→新字 ns','旧末字→新字 ns','CH0首点','CH1首点','说明'}, ...
    'RowName',{},'ColumnWidth',{75,55,120,125,135,75,75,420});
uibutton(rg,'Text','查询最新状态 / 触发记录','ButtonPushedFcn',@(~,~)execute('status'));
sg=uigridlayout(scopeSetupPage,[7 1]);sg.RowHeight={38,38,38,'1x',38,42,72};
scopeTop=uigridlayout(sg,[1 6]);scopeTop.ColumnWidth={110,110,110,110,85,'1x'};
uilabel(scopeTop,'Text','时基 us/div');timeScale=uieditfield(scopeTop,'numeric','Value',100);
uilabel(scopeTop,'Text','水平位置 us');timePosition=uieditfield(scopeTop,'numeric','Value',0);
uilabel(scopeTop,'Text','绑定序列号');scopeSerial=uieditfield(scopeTop,'text','Value','','Placeholder','可留空；IP/型号在设备页');
triggerGrid=uigridlayout(sg,[1 8]);triggerGrid.ColumnWidth={55,130,55,140,70,95,70,'1x'};
uilabel(triggerGrid,'Text','触发源');triggerSource=uidropdown(triggerGrid,'Items',{'CHANnel1','CHANnel2','AUX'},'Value','CHANnel1');
uilabel(triggerGrid,'Text','边沿');triggerSlope=uidropdown(triggerGrid,'Items',{'POSitive','NEGative','EITHer'},'Value','POSitive');
uilabel(triggerGrid,'Text','电平 V');triggerLevel=uieditfield(triggerGrid,'numeric','Value',.1);
uilabel(triggerGrid,'Text','扫描');triggerSweep=uidropdown(triggerGrid,'Items',{'TRIGgered','AUTO'},'Value','TRIGgered');
acquireGrid=uigridlayout(sg,[1 4]);acquireGrid.ColumnWidth={240,105,100,'1x'};
rawAcquire=uicheckbox(acquireGrid,'Text','应用 RAW 采集（关闭插值 / WORD）','Value',false);
uilabel(acquireGrid,'Text','采样率 GSa/s');sampleRate=uieditfield(acquireGrid,'numeric','Value',8,'Limits',[.001 256]);
uilabel(acquireGrid,'Text','记录点数按 10 格时基计算；读回确认后需重新采集。','WordWrap','on');
scopeTable=uitable(sg,'ColumnName',{'通道','显示','V/div','偏置 V','输入 / 阻抗','导出数据'},'RowName',{}, ...
    'ColumnEditable',[false true true true true true], ...
    'ColumnFormat',{'numeric','logical','numeric','numeric',{'DC50','DC','AC'},'logical'}, ...
    'ColumnWidth',{75,75,100,100,150,110});
scopeActions=uigridlayout(sg,[1 4]);scopeActions.ColumnWidth=repmat({'1x'},1,4);
scopeOps={'scope_connect','scope_settings','scope_apply','scope_single'};
scopeLabels={'连接 / 核对','读回当前设置','应用设置并读回','单次采集 / 等待'};
for k=1:4,op=scopeOps{k};uibutton(scopeActions,'Text',scopeLabels{k},'ButtonPushedFcn',@(~,~)execute(op));end
uilabel(sg,'Text','设置按钮会停止示波器。勾选 RAW 并应用设置后，再进行单次采集和保存数据。采样率过低会限制带宽；截图只读取当前屏幕。','WordWrap','on');
scopeReadback=uitextarea(sg,'Editable','off','Value',{'尚未读取示波器设置。'});
captureGrid=uigridlayout(scopeTab,[7 1]);captureGrid.RowHeight={50,36,46,46,46,70,'1x'};
uilabel(captureGrid,'Text','保存示波器当前已有波形为 MATLAB 数据。不触发新采集，不改时基、量程或触发设置。建议先在示波器按 Stop，固定同一次记录。','WordWrap','on','FontWeight','bold');
captureChannels=uigridlayout(captureGrid,[1 8]);captureChannels.Padding=[0 0 0 0];captureChecks=gobjects(1,8);
for k=1:8,c=k;captureChecks(k)=uicheckbox(captureChannels,'Text',sprintf('CH%d',c),'Value',c<=2,'ValueChangedFcn',@(src,~)selectCaptureChannel(c,src.Value));end
uibutton(captureGrid,'Text','将当前波形保存为 MAT','ButtonPushedFcn',@(~,~)execute('capture'));
uibutton(captureGrid,'Text','保存屏幕 PNG','ButtonPushedFcn',@(~,~)execute('scope_screenshot'));
uibutton(captureGrid,'Text','查看最近保存的数据 / 截图','ButtonPushedFcn',@(~,~)showScopeResult);
capturePath=uitextarea(captureGrid,'Editable','off','Value',{'尚未保存。MAT 文件包含 capture.channels{k}.time_s、voltage_v、raw_codes 和仪器元数据。'});
uilabel(captureGrid,'Text','文件自动保存到工作区根目录 DDS_Agility_NLFM，使用时间戳避免覆盖；下方状态和此页显示完整路径。若当前记录不是 RAW BYTE/WORD，保存会报错，不会偷偷改设置或重新采集。需要新采集时，去设备连接 → 示波器设置 / 主动采集。','WordWrap','on','VerticalAlignment','top');
scopeTable.CellEditCallback=@(~,~)syncCaptureChannels;
state=uilabel(layout,'Text','本地编辑 / 未连接。模式切换不会立即改变 FPGA；加载时先停止。', ...
    'WordWrap','on','FontSize',12,'FontColor',colors.muted);
cw_hop_panel(cwTab,@cwConfiguration);
app=struct('Figure',f,'Revision',panelRevision,'Mode',mode,'Channels',wave,'PRI',pri, ...
    'Stitch',stitch,'Compensation',comp,'State',state, ...
    'Log',log,'Config',@getConfig,'Preview',@()execute('offline'),'Result',@getResult, ...
    'Settings',@readSettings,'ApplySettings',@applySettings,'SaveConfig',@saveConfig, ...
    'LoadConfig',@loadConfig,'Export',@exportResults,'Comparison',compareTable,'Status',statusTable, ...
    'Timings',@getTimings,'TimingTable',timingTable,'ModelDetails',modelTable,'ScopeTable',scopeTable, ...
    'Devices',struct('FPGAHost',host,'FPGAPort',port,'ScopeHost',scopeHost,'ScopeModel',scopeModel,'AWGHost',awgHost),'CWSequence',cwTab.UserData,'Tabs',tabs,'ControlPage',controlPage,'AnalysisPage',analysisPage, ...
    'ControlTabs',controlTabs,'WaveTabs',waveTabs,'AnalysisTabs',analysisTabs, ...
    'CaptureChannels',captureChecks,'CapturePath',capturePath, ...
    'SignalTab',signalTab,'WavePanel',waveTab, ...
    'FrequencyAxes',frequencyAxes,'EnvelopeAxes',envelopeAxes,'Execute',@execute,'ScopeReadback',scopeReadback, ...
    'Workflow',@workflow,'ActionButtons',buttons(1:4), ...
    'DraftBadge',draftBadge,'DeviceBadge',deviceBadge,'OutputBadge',outputBadge,'NextStep',nextStep, ...
    'Editor',struct('Channel',editChannel,'Kinds',kindButtons,'Start',firstField,'Stop',lastField, ...
    'Width',widthField,'Delay',delayField,'Amplitude',amplitudeField,'Phase',phaseField,'Advance',advanceField, ...
    'Trim',trimField,'Zone',zoneField,'Enabled',enableField,'Tabs',parameterTabs), ...
    'FullParameterTab',allParametersTab,'DetailTabs',detailTabs);
f.UserData=app;applyScopeSettings(s);updateMode;refreshComparison;applyTheme;

    function showDevice
        tabs.SelectedTab=controlPage;controlTabs.SelectedTab=deviceTab;
    end
    function showQuality
        tabs.SelectedTab=controlPage;controlTabs.SelectedTab=wavePage;waveTabs.SelectedTab=qualityTab;
    end
    function [table,index]=editingRow
        table=wave;index=editChannel.Value;
    end
    function selectEditor(~,~)
        commitEditor;
        syncEditor;
    end
    function chooseKind(kind)
        editCell(1,kind);
    end
    function editCell(column,value)
        if syncing || busy,return,end
        [table,index]=editingRow;
        if ~isempty(editorOwner),table=editorOwner.table;index=editorOwner.index;end
        rows=table.Data;rows{index,column}=value;
        if strcmp(rows{index,1},'CW') && ismember(column,[1 2 3]),rows{index,3}=rows{index,2};end
        table.Data=rows;edited;
    end
    function changeZone(~,~)
        if busy,return,end
        [table,index]=editingRow;rows=table.Data;
        rows{index,10}=zoneField.Value;
        table.Data=rows;edited;
    end
    function tableEdited(table,event)
        rows=table.Data;r=event.Indices(1);c=event.Indices(2);
        if strcmp(rows{r,1},'CW') && ismember(c,[1 2 3])
            if c==3,rows{r,2}=rows{r,3};else,rows{r,3}=rows{r,2};end
        end
        table.Data=rows;edited;
    end
    function syncEditor
        syncing=true;syncCleanup=onCleanup(@releaseSync); %#ok<NASGU>
        [table,index]=editingRow;row=table.Data(index,:);
        isLfm=strcmp(mode.Value,'lfm');derived=isLfm && (stitch.Value || comp.Value);
        isCW=strcmp(row{1},'CW');
        for i=1:3
            chosen=strcmp(row{1},kinds{i});kindButtons(i).Value=chosen;kindButtons(i).Enable=onOff(~derived && ~busy);
            kindButtons(i).BackgroundColor=[.93 .95 .98];kindButtons(i).FontColor=colors.ink;
            if chosen,kindButtons(i).BackgroundColor=colors.blue;kindButtons(i).FontColor=[1 1 1];end
        end
        controls={firstField,lastField,widthField,delayField,amplitudeField,phaseField,advanceField,trimField};
        columnsToShow=[2 3 4 5 6 7 8 9];
        limit=500;
        widthField.Limits=[eps inf];
        for i=1:numel(controls)
            value=row{columnsToShow(i)};
            if isnumeric(value) && isscalar(value) && isfinite(value) && isreal(value)
                if controls{i}==amplitudeField && (value<0 || value>1),continue,end
                if controls{i}==widthField && value<=0,continue,end
                controls{i}.Value=value;
            end
            controls{i}.Enable=onOff(~busy);
        end
        if widthField.Value<=limit,widthField.Limits=[eps limit];end
        if ismember(row{10},[1 2]),zoneField.Value=row{10};end
        enableField.Value=row{11};enableField.Enable=onOff(~busy);zoneField.Enable=onOff(~busy);
        editChannel.Enable=onOff(~busy);
        firstField.Enable=onOff(~derived && ~busy);lastField.Enable=onOff(~derived && ~isCW && ~busy);
        firstLabel.Text='起频 MHz';lastLabel.Text='止频 MHz';lastLabel.Visible='on';lastField.Visible='on';
        if isCW
            firstLabel.Text='频率 MHz';lastLabel.Visible='off';lastField.Visible='off';
            editorNote.Text='CW 只设置一个频率。通道开关在预装后生效；立即停波请按“停止输出”。';
        elseif derived
            editorNote.Text='频率由共同 RF 目标推导。请在“LFM 拼接与补偿”调整共同目标。';
        elseif strcmp(row{1},'NLFM')
            editorNote.Text='二次扫频：f(t)=f0+(f1−f0)(t/T)^2。修改不会立即改变输出。';
        else,editorNote.Text='线性扫频。修改不会立即改变输出，预装时统一应用两路。';end
        rows=table.Data;first=1;
        labels=[summary0 summary1];
        for c=1:2
            item=rows(first+c-1,:);enabled='启用';if ~item{11},enabled='禁用';end
            labels(c).Text=sprintf('CH%d  ·  %s  ·  %s\n%g → %g MHz    |    %g us', ...
                c-1,item{1},enabled,item{2},item{3},item{4});
        end
        repetition.Text=sprintf('%.4g kHz',1000/pri.Value);
        editorOwner=struct('table',table,'index',index);editorValues=visibleEditorValues;
        syncing=false;
    end
    function releaseSync
        syncing=false;
    end
    function values=visibleEditorValues
        values={firstField.Value,lastField.Value,widthField.Value,delayField.Value, ...
            amplitudeField.Value,phaseField.Value,advanceField.Value,trimField.Value,zoneField.Value,enableField.Value};
    end
    function changed=commitEditor
        % Commit only values changed since rendering. Programmatic table edits
        % remain authoritative, and the owner is the outgoing channel/group.
        changed=false;
        if busy || syncing || isempty(editorOwner) || isempty(editorValues),return,end
        values=visibleEditorValues;changedColumns=find(~cellfun(@isequaln,values,editorValues));
        if isempty(changedColumns),return,end
        table=editorOwner.table;index=editorOwner.index;rows=table.Data;
        controls={firstField,lastField,widthField,delayField,amplitudeField,phaseField,advanceField,trimField,zoneField,enableField};
        for column=changedColumns
            if strcmp(controls{column}.Enable,'off'),continue,end
            if column==2 && strcmp(rows{index,1},'CW'),continue,end
            rows{index,column+1}=values{column};changed=true;
        end
        if ~changed,return,end
        if strcmp(rows{index,1},'CW'),rows{index,3}=rows{index,2};end
        table.Data=rows;editorValues=values;
        previewError='';title(frequencyAxes,'旧预览 · 参数已修改');title(envelopeAxes,'旧预览 · 重新预览后更新');
    end
    function p=workflow
        st=[];
        if strcmp(statusEndpoint,endpointKey),st=lastStatus;end
        p=waveform_control_state(readSettings,previewCfg,knownLoaded(),st,uncertain,busy);
    end
    function refreshWorkflow
        p=workflow;draftBadge.Text=p.draft;deviceBadge.Text=p.device;outputBadge.Text=p.output;nextStep.Text=p.next;
        outputBadge.FontColor=colors.muted;
        if contains(p.output,'输出') && strcmp(p.output,'正在输出'),outputBadge.FontColor=colors.green;end
        if contains(p.output,'FAULT') || uncertain,outputBadge.FontColor=colors.red;end
        buttons(1).Enable=onOff(~busy);buttons(2).Enable=onOff(p.load);buttons(3).Enable=onOff(p.start);
        buttons(4).Enable=onOff(~busy);globalStop.Enable=onOff(~busy);refreshButton.Enable=onOff(~busy);
        for i=5:6,buttons(i).Enable=onOff(~busy);end
        for i=1:3
            buttons(i).BackgroundColor=[.90 .93 .97];buttons(i).FontColor=colors.ink;buttons(i).FontWeight='bold';
        end
        next=1;if p.load,next=2;end;if p.start,next=3;end
        buttons(next).BackgroundColor=colors.blue;buttons(next).FontColor=[1 1 1];
        if ~isempty(previewError)
            nextStep.Text=['预览失败：' previewError];nextStep.FontColor=colors.red;nextStep.Tooltip=previewError;
        else,nextStep.FontColor=colors.muted;nextStep.Tooltip=p.next;end
    end
    function key=endpointKey
        key=[host.Value ':' num2str(port.Value)];
    end
    function endpointChanged(~,~)
        refreshComparison;refreshWorkflow;
        state.Text='设备地址已修改；显示状态待重新查询，没有连接新设备。';
    end
    function applyTheme
        for widget=reshape(findall(f,'-property','FontName'),1,[])
            widget.FontName='Microsoft YaHei UI';
        end
        for grid=reshape(findall(f,'Type','uigridlayout'),1,[]),grid.BackgroundColor=colors.bg;end
        basic.BackgroundColor=[1 1 1];fine.BackgroundColor=[1 1 1];eg.BackgroundColor=[1 1 1];right.BackgroundColor=[1 1 1];
        for ax=[frequencyAxes envelopeAxes]
            ax.Color=[1 1 1];ax.XColor=colors.muted;ax.YColor=colors.muted;ax.GridAlpha=.12;
        end
    end

    function cfg=cwConfiguration
        % The CW table is independent of the other waveform draft editor.
        cfg=cw_hop_connection(workspaceRoot,host.Value,port.Value);
    end
    function settings=readSettings
        commitEditor;
        settings=s;settings.experiment=mode.Value;settings.pri_us=pri.Value;
        settings.cw_sequence=cwTab.UserData.Read();
        settings.channels=wave.Data;
        settings.stitch_enabled=stitch.Value;
        settings.stitch_start_mhz=startMHz.Value;settings.stitch_stop_mhz=stopMHz.Value;
        settings.compensation_enabled=comp.Value;settings.quality_file=qualityFile.Value;
        settings.fpga_host=host.Value;settings.fpga_port=port.Value;
        settings.scope_host=scopeHost.Value;settings.scope_model=scopeModel.Value;
        settings.awg_host=awgHost.Value;
        settings.scope_expected_serial=scopeSerial.Value;
        data=scopeTable.Data;channels=struct('channel',{},'display',{},'scale_v',{},'offset_v',{},'coupling',{});
        for c=1:size(data,1)
            channels(c)=struct('channel',data{c,1},'display',data{c,2},'scale_v',data{c,3}, ...
                'offset_v',data{c,4},'coupling',data{c,5});
        end
        settings.scope_channels=cell2mat(data(cell2mat(data(:,6)),1)).';
        settings.scope_settings=struct('timebase_scale_s',timeScale.Value*1e-6, ...
            'timebase_position_s',timePosition.Value*1e-6,'channels',channels, ...
            'trigger',struct('source',triggerSource.Value,'slope',triggerSlope.Value, ...
            'level_v',triggerLevel.Value,'sweep',triggerSweep.Value));
        if rawAcquire.Value
            settings.scope_settings.raw_acquisition=true;
            settings.scope_settings.sample_rate_hz=sampleRate.Value*1e9;
            settings.scope_settings.acquire_points=round(10*timeScale.Value*1e-6*sampleRate.Value*1e9);
        end
    end
    function cfg=getConfig
        cfg=waveform_config(readSettings,workspaceRoot);
    end
    function out=getResult
        out=lastResult;
    end
    function out=getTimings
        out=timings;
    end
    function changeMode(~,~)
        previous=readSettings;previous.experiment=currentMode;modeCache(currentMode)=previous;
        next=mode.Value;
        if isKey(modeCache,next),data=modeCache(next);else,data=waveform_config('defaults',next);end
        data.fpga_host=host.Value;data.fpga_port=port.Value;data.scope_host=scopeHost.Value;
        data.scope_model=scopeModel.Value;data.scope_settings=previous.scope_settings;
        data.scope_channels=previous.scope_channels;data.scope_expected_serial=scopeSerial.Value;
        applySettings(data);state.Text='已切换本地编辑模式并保留此前编辑；FPGA 未改变。';
    end
    function resetMode(~,~)
        previous=readSettings;
        data=waveform_config('defaults',mode.Value);data.fpga_host=host.Value;data.fpga_port=port.Value;
        data.scope_host=scopeHost.Value;data.scope_model=scopeModel.Value;data.awg_host=awgHost.Value;
        data.scope_settings=previous.scope_settings;data.scope_channels=previous.scope_channels;
        data.scope_expected_serial=previous.scope_expected_serial;
        applySettings(data);state.Text='已载入本模式的本地示例。FPGA 未改变；编辑参数后请重新加载。';
    end
    function applySettings(data)
        if isfield(data,'cw_sequence'),cwTab.UserData.Apply(data.cw_sequence);end
        editorOwner=[];editorValues={};previewError='';
        s=data;mode.Value=s.experiment;currentMode=s.experiment;
        wave.Data=s.channels;pri.Value=s.pri_us;
        stitch.Value=s.stitch_enabled;comp.Value=s.compensation_enabled;
        qualityFile.Value=s.quality_file;
        startMHz.Value=s.stitch_start_mhz;stopMHz.Value=s.stitch_stop_mhz;
        host.Value=s.fpga_host;port.Value=s.fpga_port;scopeHost.Value=s.scope_host;scopeModel.Value=s.scope_model;
        if isfield(s,'awg_host'),awgHost.Value=s.awg_host;end
        applyScopeSettings(s);updateMode;refreshModel;refreshComparison;
    end
    function updateMode
        isLfm=strcmp(mode.Value,'lfm');
        controls={stitch,comp,qualityFile,modelButton};
        for i=1:numel(controls),controls{i}.Enable=onOff(isLfm);end
        startMHz.Enable=onOff(isLfm && (stitch.Value || comp.Value));stopMHz.Enable=startMHz.Enable;
        editable=true(1,11);if isLfm && (stitch.Value || comp.Value),editable(1:3)=false;end
        wave.ColumnEditable=editable;
        left.RowHeight={350,100};if isLfm,left.RowHeight={350,120};end
        waveNote.Text='每通道最长 500 us。两路共用 PRI，起点独立；通道勾选在预装后生效。';
        if isLfm,waveNote.Text=sprintf('LFM 质量模式\n相干拼接：%s   H 预失真：%s',onOff(stitch.Value),onOff(comp.Value));end
        qualityLink.Enable=onOff(isLfm);
        qualityLink.Visible=onOff(isLfm);
        wg.RowHeight={'1x',0};if isLfm,wg.RowHeight={'1x',32};end
        tabs.SelectedTab=controlPage;controlTabs.SelectedTab=wavePage;waveTabs.SelectedTab=signalTab;
        previewCfg=[];
        cla(frequencyAxes);cla(envelopeAxes);
        title(frequencyAxes,'频率轨迹 · 点击“1 预览波形”');title(envelopeAxes,'数字幅度包络 · 尚未预览');
        refreshDerived;syncEditor;refreshWorkflow;
    end
    function edited(~,~)
        commitEditor;previewError='';
        editable=true(1,11);if strcmp(mode.Value,'lfm') && (stitch.Value || comp.Value),editable(1:3)=false;end
        wave.ColumnEditable=editable;
        startMHz.Enable=onOff(strcmp(mode.Value,'lfm') && (stitch.Value || comp.Value));stopMHz.Enable=startMHz.Enable;
        refreshDerived;syncEditor;refreshComparison;refreshWorkflow;
        state.Text='已修改本地参数；FPGA 不会跟随编辑自动改变。';
        p=workflow;
        if ~p.preview_matches
            title(frequencyAxes,'旧预览 · 参数已修改');title(envelopeAxes,'旧预览 · 重新预览后更新');
        end
    end
    function refreshDerived
        if strcmp(mode.Value,'lfm') && (stitch.Value || comp.Value)
            try
                cfg=getConfig;
                for c=1:2,wave.Data{c,2}=cfg.ch(c).start_MHz;wave.Data{c,3}=cfg.ch(c).stop_MHz;end
                starts=[cfg.ch.delay_us];ends=starts+[cfg.ch.width_us];
                seamNote.Text=sprintf('共同目标长度 %.6g us；重叠 %.6g us；CH1 在 %.6g us 开始交接。', ...
                    max(ends)-min(starts),min(ends)-max(starts),starts(2));
            catch err,seamNote.Text=err.message;end
        end
    end
    function chooseModel(~,~)
        [name,folder]=uigetfile('*.mat','选择真实 LFM 补偿配置');
        if isequal(name,0),return,end
        qualityFile.Value=fullfile(folder,name);modelChanged;
    end
    function execute(operation)
        if strcmp(operation,'stop') && cwTab.UserData.IsActive()
            cwTab.UserData.Stop();return
        end
        % Device actions require explicit button presses; no automatic retries.
        if busy,return,end
        if commitEditor,edited;end
        p=workflow;
        allowed=true;
        switch operation
            case {'load','generate'},allowed=p.load;
            case 'start',allowed=p.start;
        end
        if ~allowed
            err=MException('DDSPanel:Workflow','当前不可执行 %s。%s',operation,p.next);
            lastResult=struct('state','ERROR','error',err.message,'identifier',err.identifier);
            showError(err);refreshWorkflow;return
        end
        busy=true;mode.Enable='off';
        pri.Enable='off';
        state.Text=['执行中：' operation];refreshWorkflow;syncEditor;
        cleanup=onCleanup(@restoreButtons);
        drawnow;
        transportStarted=false;transportReturned=false;
        try
            if strcmp(operation,'offline')
                previewCfg=[];previewError='';cla(frequencyAxes);cla(envelopeAxes);
            end
            if ismember(operation,{'boot','inventory'})
                if strcmp(operation,'boot'),loadedCfg=[];statusEndpoint='';uncertain=false;end
                out=launch(operation);lastResult=out;state.Text=out.summary;appendLog(out.summary);return
            end
            if ismember(operation,{'offline','load','generate'})
                cfg=getConfig;refreshDerived;
                cfg.ui.preview_axes=[frequencyAxes envelopeAxes];
                if strcmp(operation,'offline'),previewCfg=[];end
            else
                cfg=waveform_config(readSettings,workspaceRoot,true);
            end
            cfg.ui.verbose=false;
            if isfield(cfg.fpga,'expected_build_id')
                identity.Text=sprintf('ABI00030003；匹配 PS build ID = 0x%08X。',cfg.fpga.expected_build_id);
            else,identity.Text='匹配清单未就绪：可预览或诊断；加载、启动会被拒绝。';end
            if startsWith(operation,'scope_') || strcmp(operation,'capture')
                scopeOperation=erase(operation,'scope_');
                out=waveform.scope(cfg,scopeOperation);scopeResult=out;lastResult=out;scopeHistory{end+1}=archivable(out);
                state.Text=['示波器 ' scopeOperation ' 已完成；FPGA 状态未更新。'];appendLog(state.Text);
                if isfield(out,'settings'),scopeReadback.Value=cellstr(splitlines(string(jsonencode(out.settings,PrettyPrint=true))));end
                for field={'output_file','screenshot_file'}
                    if isfield(out,field{1})
                        attachments{end+1}=out.(field{1});appendLog(out.(field{1}));
                        capturePaths{end+1}=out.(field{1});capturePath.Value=capturePaths(max(1,end-5):end);
                    end
                end
                return
            end
            if ~strcmp(operation,'offline')
                transportStarted=true;
                statusEndpoint='';
                if ismember(operation,{'load','generate'}),loadedCfg=[];end
            end
            out=waveform_controller(operation,cfg);transportReturned=true;lastResult=out;state.Text=out.summary;appendLog(out.summary);
            if strcmp(operation,'offline') && isfield(out,'packet'),previewCfg=cfg;end
            if isfield(out,'loaded_cfg'),loadedCfg=out.loaded_cfg;end
            refreshComparison;
            if isfield(out,'unknown_outcome'),uncertain=out.unknown_outcome;end
            if isfield(out,'unknown_outcome') && out.unknown_outcome
                state.Text=[out.summary ' 请先查询状态，勿重复切换。'];
            end
            if isfield(out,'status')
                st=out.status;received='未确认';if isfield(out,'received') && out.received,received='已确认';end
                lastStatus=st;statusEndpoint=endpointKey;snapshots{end+1}=struct('local_time',stamp(),'operation',operation,'status',st);
                deviceBadge.Tooltip=['最后查询：' stamp() '  /  ' endpointKey];
                outputBadge.Tooltip='显示最后一次 FPGA 查询结果；外触发后点击“刷新状态”更新。';
                refreshStatus(st,received);recordTiming(st);refreshComparison;
                if all(isfield(st,{'preloaded','effective'}))
                    appendLog(sprintf('PS 接收=%s | 已预装=%d | 已生效=%d',received,st.preloaded,st.effective));
                end
                appendLog(jsonencode(st));
            end
        catch err
            if strcmp(operation,'offline')
                previewCfg=[];previewError=err.message;
                cla(frequencyAxes);cla(envelopeAxes);
                title(frequencyAxes,'预览失败 · 请修正参数');title(envelopeAxes,'尚无有效预览');
            end
            if transportStarted && ~transportReturned
                statusEndpoint='';
                if ismember(operation,{'load','generate','start','stop'}),uncertain=true;end
            end
            if transportReturned
                out.ui_error=struct('message',err.message,'identifier',err.identifier);lastResult=out;
                state.Text=['操作已有结果；界面更新失败：' err.message ' 请刷新状态。'];
            else
                lastResult=struct('state','ERROR','error',err.message,'identifier',err.identifier);
                state.Text=['操作未完成：' err.message];
            end
            appendLog(state.Text);
            state.Tooltip=state.Text;
        end
    end
    function restoreButtons
        busy=false;
        if ~isvalid(f),return,end
        mode.Enable='on';pri.Enable='on';
        syncEditor;refreshWorkflow;
    end
    function appendLog(message)
        fullLog{end+1}=[stamp() '  ' char(string(message))];
        log.Value=fullLog(max(1,end-49):end);
    end
    function saveConfig(path)
        waveform_config_tools('save',readSettings,path);appendLog(['配置已保存：' char(path)]);
    end
    function loadBenchLfm(~,~)
        try
            applySettings(wideband_lfm_profile(workspaceRoot));
            state.Text='已加载 1ms LFM 示例；补偿关闭，未连接/预装/出波。请重新测量并加载补偿模型。';appendLog(state.Text);
        catch err,showError(err);end
    end
    function showModel
        refreshModel;tabs.SelectedTab=analysisPage;analysisTabs.SelectedTab=modelTab;
    end
    function openLfmReport
        path=fullfile(workspaceRoot,'docs','CURRENT_FUNCTIONS.md');
        if isfile(path)
            reportViewer.Value=cellstr(splitlines(string(fileread(path))));
            tabs.SelectedTab=analysisPage;analysisTabs.SelectedTab=exportTab;
        else,showError(MException('DDSPanel:Report','实测报告不存在：%s',path));end
    end
    function loadConfig(path)
        data=waveform_config_tools('load',path);previous=readSettings;
        try,applySettings(data);catch err,applySettings(previous);rethrow(err);end
        state.Text='配置已读取到本地；没有连接设备或自动预装。';appendLog([state.Text ' ' char(path)]);
    end
    function out=exportResults(folder)
        refreshComparison;refreshModel;
        bundle=struct('settings',readSettings,'loaded_cfg',knownLoaded(), ...
            'last_status',lastStatus,'status_snapshots',{snapshots},'timings',timings, ...
            'log',{fullLog},'attachments',{unique(attachments,'stable')}, ...
            'last_result',archivable(lastResult),'last_scope_result',archivable(scopeResult),'scope_history',{scopeHistory}, ...
            'model_details',{modelTable.Data}, ...
            'status_display',{statusTable.Data},'selected_delivery','current_waveform_system', ...
            'board_and_rf_validation','NOT_CERTIFIED_BY_EXPORT');
        delivery=fullfile(workspaceRoot,'delivery','current_system.json');
        if isfile(delivery),bundle.selected_delivery_manifest=jsondecode(fileread(delivery));end
        out=waveform_config_tools('export',bundle,folder);appendLog(['实验已导出：' char(folder)]);
    end
    function saveDialog(~,~)
        [name,folder]=uiputfile({'*.mat','MATLAB 配置';'*.json','JSON 配置'},'保存当前配置','dds_config.mat');
        if isequal(name,0),return,end
        try,saveConfig(fullfile(folder,name));catch err,showError(err);end
    end
    function loadDialog(~,~)
        [name,folder]=uigetfile({'*.mat;*.json','DDS 面板配置'},'读取配置');
        if isequal(name,0),return,end
        try,loadConfig(fullfile(folder,name));catch err,showError(err);end
    end
    function exportDialog(~,~)
        parent=uigetdir(fullfile(workspaceRoot,'reports'),'选择导出父目录（会创建新实验文件夹）');
        if isequal(parent,0),return,end
        folder=fullfile(parent,['experiment_' char(datetime('now','Format','yyyyMMdd_HHmmss_SSS'))]);
        try,exportResults(folder);catch err,showError(err);end
    end
    function showError(err)
        state.Text=['操作未完成：' err.message];appendLog(state.Text);
    end
    function cfg=knownLoaded
        cfg=loadedCfg;
        if isempty(cfg),return,end
        if ~strcmp(cfg.fpga.host,host.Value) || cfg.fpga.port~=port.Value,cfg=[];end
    end
    function refreshComparison
        compareTable.Data=waveform_config_tools('compare',readSettings,knownLoaded());
        if isempty(knownLoaded())
            compareNote.Text='本会话没有此设备的确认预装参数；FPGA 状态不能还原全部配置。读取配置文件只改变本地编辑。';
        else
            compareNote.Text='确认预装列为本会话已确认下发的参数；当前编辑有差异时，“启动已加载”仍使用此前计划。';
        end
    end
    function modelChanged(~,~)
        refreshModel;edited;
    end
    function refreshModel
        try,modelTable.Data=waveform_config_tools('model',qualityFile.Value);
        catch err,modelTable.Data={'状态',err.message};end
    end
    function scopeModelChanged(~,~)
        data=readSettings;data.scope_model=scopeModel.Value;
        applyScopeSettings(data);appendLog('已切换本地示波器型号；UXR 输入限制为 DC50。未设置设备。');
    end
    function applyScopeSettings(data)
        rawAcquire.Value=false;
        limit=8;if strcmp(data.scope_model,'UXR0134A'),limit=4;end
        rows=cell(limit,6);
        for c=1:limit,rows(c,:)={c,c<=2,.2,0,'DC',ismember(c,data.scope_channels)};end
        if isfield(data,'scope_settings')
            settings=data.scope_settings;timeScale.Value=settings.timebase_scale_s*1e6;
            if isfield(settings,'raw_acquisition'),rawAcquire.Value=logical(settings.raw_acquisition);end
            if isfield(settings,'sample_rate_hz'),sampleRate.Value=settings.sample_rate_hz/1e9;end
            timePosition.Value=settings.timebase_position_s*1e6;
            for c=1:numel(settings.channels)
                q=settings.channels(c);if q.channel>limit,continue,end
                rows(q.channel,1:5)={q.channel,q.display,q.scale_v,q.offset_v,q.coupling};
            end
            trigger=settings.trigger;
            triggerSlope.Value=trigger.slope;triggerLevel.Value=trigger.level_v;triggerSweep.Value=trigger.sweep;
        else,trigger=struct('source','CHANnel1');end
        if limit==4,rows(:,5)={'DC50'};end
        scopeTable.Data=rows;
        syncCaptureChannels;
        format=scopeTable.ColumnFormat;
        if limit==4,format{5}={'DC50'};else,format{5}={'DC50','DC','AC'};end
        scopeTable.ColumnFormat=format;
        triggerSource.Items=[arrayfun(@(c)sprintf('CHANnel%d',c),1:limit,'UniformOutput',false),{'AUX'}];
        if ismember(trigger.source,triggerSource.Items),triggerSource.Value=trigger.source;else,triggerSource.Value='CHANnel1';end
        scopeSerial.Value='';if isfield(data,'scope_expected_serial'),scopeSerial.Value=data.scope_expected_serial;end
    end
    function selectCaptureChannel(c,value)
        if c<=size(scopeTable.Data,1),scopeTable.Data{c,6}=value;end
    end
    function syncCaptureChannels
        for c=1:8
            available=c<=size(scopeTable.Data,1);captureChecks(c).Visible=onOff(available);
            if available,captureChecks(c).Value=scopeTable.Data{c,6};else,captureChecks(c).Value=false;end
        end
    end
    function refreshStatus(st,received)
        if ~all(isfield(st,{'preloaded','effective','armed','hardware_fault'})),return,end
        statusTable.Data=waveform_config_tools('status',st,knownLoaded(), ...
            [host.Value ':' num2str(port.Value) ' / ' stamp()],received);
    end
    function showScopeResult
        for i=numel(scopeHistory):-1:1
            out=scopeHistory{i};
            if isfield(out,'screenshot_file')
                figure('Name','示波器原始屏幕 PNG');image(imread(out.screenshot_file));axis image off;return
            elseif isfield(out,'output_file') && isfield(out,'channels')
                saved=load(out.output_file,'capture');out=saved.capture;
                figure('Name','示波器已有原始采集（显示抽点，导出保留全部数据）');hold on;
                for c=1:numel(out.channels)
                    row=out.channels{c};indices=1:max(1,ceil(numel(row.time_s)/100000)):numel(row.time_s);
                    plot(row.time_s(indices)*1e6,row.voltage_v(indices),'DisplayName',sprintf('CH%d',row.channel));
                end
                xlabel('仪器原始时间 / us');ylabel('V');legend('show');grid on;return
            end
        end
        state.Text='尚未保存示波器数据或截图。';
    end
    function recordTiming(st)
        source='TCP_STATUS_BOARD_NOT_CERTIFIED';
        if ismember(lower(host.Value),{'localhost','127.0.0.1','::1'}),source='MOCK_TCP';end
        item=waveform_config_tools('timing',st,source);
        item.endpoint=[host.Value ':' num2str(port.Value)];
        if isempty(item.operation_id) || strcmp(item.operation_id,'0'),return,end
        existing=[];
        for i=1:numel(timings)
            if strcmp(timings(i).operation_id,item.operation_id) && strcmp(timings(i).boot_epoch,item.boot_epoch) && ...
                    strcmp(timings(i).source,item.source) && strcmp(timings(i).endpoint,item.endpoint),existing=i;break,end
        end
        if isempty(timings),timings=item;
        elseif isempty(existing),timings(end+1)=item;else,timings(existing)=item;end
        rows=cell(numel(timings),8);
        for i=1:numel(timings)
            t=timings(i);lanes={'未知','未知'};
            if numel(t.first_valid_lane)==2
                for c=1:2,if ~t.enabled_channels(c),lanes{c}='禁用';else,lanes{c}=num2str(t.first_valid_lane(c));end,end
            end
            rows(i,:)={t.operation_id,t.valid,t.accept_to_output_ns,t.sync_edge_to_output_ns, ...
                t.old_word_to_new_word_ns,lanes{1},lanes{2},t.reason};
        end
        timingTable.Data=rows;
    end
    function out=launch(operation)
        binding=fullfile(workspaceRoot,'delivery','device_launcher.json');
        assert(isfile(binding),'Waveform:Deployment','尚未配置当前 Linux 交付的设备启动命令。');
        launcher=jsondecode(fileread(binding));key=[operation '_command'];
        assert(isfield(launcher,key) && ~isempty(launcher.(key)),'Waveform:Deployment','当前交付尚未配置此设备操作。');
        argv=cellstr(string(launcher.(key)));
        for k=1:numel(argv)
            assert(~any(ismember(argv{k},[char(39) newline char(13)])),'Waveform:Deployment','设备命令含无效字符。');
            argv{k}=[char(39) argv{k} char(39)];
        end
        assert(~initJournal.Value,'Waveform:Deployment','本次交付不初始化启动记录。');
        [code,console]=system(strjoin(argv,' '));
        appendLog(console);assert(code==0,'DDSPanel:JTAG','JTAG 操作失败；查看日志，没有自动出波。');
        out=struct('state','CONFIRMED','summary',[operation ' 完成；未自动发送出波命令。'],'output',console);
    end
end

function value=onOff(enabled)
if enabled,value='on';else,value='off';end
end
function value=stamp
value=char(datetime('now','Format','yyyy-MM-dd HH:mm:ss'));
end
function value=archivable(value)
if isstruct(value) && isfield(value,'figure'),value=rmfield(value,'figure');end
if isstruct(value) && isfield(value,'output_file') && isfield(value,'channels') && iscell(value.channels)
    for c=1:numel(value.channels)
        row=value.channels{c};
        fields={'ieee_block','raw_bytes','raw_codes','time_s','voltage_v','sample_valid'};
        for i=1:numel(fields),if isfield(row,fields{i}),row=rmfield(row,fields{i});end,end
        value.channels{c}=row;
    end
end
end
