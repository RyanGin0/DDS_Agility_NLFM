function view = buildBasicPage(parent,config,callbacks)
%BUILDBASICPAGE Build controls only; Controller owns all configuration writes.
grid=uigridlayout(parent,[8 4]);
grid.RowHeight=repmat({28},1,8);
grid.ColumnWidth={90,'1x',90,'1x'};
grid.Scrollable='on';
initialMode=config.mode;
if strcmp(initialMode,'HOP'),initialMode='LFM';end
uilabel(grid,'Text','波形模式');
mode=uidropdown(grid,'Items',{'CW','LFM','NLFM'},'Value',initialMode, ...
    'ValueChangedFcn',callbacks.ModeChanged);
uilabel(grid,'Text','扫频方向');
direction=uidropdown(grid,'Items',{'上扫','下扫'}, ...
    'ValueChangedFcn',callbacks.SwapSweep);
spec={ ...
    'f0_hz','起始/CW GHz',1e9; 'f1_hz','终止 GHz',1e9; ...
    'pulse_s','脉宽 us',1e-6; 'pri_s','周期 us',1e-6; ...
    'amplitude','幅度 0–1',1; 'phase_deg','初相位 °',1};
fields=struct();labels=struct();units=struct();
for k=1:size(spec,1)
    key=spec{k,1};
    [fields.(key),labels.(key)]=radarlab.ui.numericField( ...
        grid,config,key,spec{k,2},spec{k,3},callbacks.Changed);
    units.(key)=spec{k,3};
end
limit=uilabel(grid,'Text','普通 CW 为现有固件定时输出；NLFM 为二次模型。','WordWrap','on');
limit.Layout.Column=[1 4];
cap=radarlab.capabilities();
rfLabel=sprintf('目标RF（%g–%g GHz）',cap.rf_band_hz/1e9);
uilabel(grid,'Text','频率输入');
frequency=uidropdown(grid,'Items',{rfLabel,'DAC基带（旧配置）'}, ...
    'ItemsData',{'RF','DAC'},'Value',config.frequency_input, ...
    'ValueChangedFcn',callbacks.Changed);
frequency.Layout.Column=[2 4];
choose= uibutton(grid,'Text','选择 NLFM 曲线','ButtonPushedFcn',callbacks.ChooseNLFM);
file=uilabel(grid,'Text','二次 NLFM','WordWrap','off');file.Layout.Column=[2 3];
clearFile=uibutton(grid,'Text','恢复二次','ButtonPushedFcn',callbacks.ClearNLFM);
useH=uicheckbox(grid,'Text','启用 H 补偿','Value',config.nlfm_compensation, ...
    'ValueChangedFcn',callbacks.Changed);
useH.Layout.Column=[1 2];
model=uibutton(grid,'Text','选择 H 模型','ButtonPushedFcn',@(~,~)callbacks.ChooseModel());
model.Layout.Column=[3 4];
view=struct('Grid',grid,'Mode',mode,'Direction',direction, ...
    'Fields',fields,'Labels',labels,'Units',units,'Limit',limit, ...
    'FrequencyInput',frequency,'ChooseNLFM',choose,'NLFMFile',file,'ClearNLFM',clearFile,'UseH',useH,'ChooseH',model);
end
