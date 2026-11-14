function view = buildHoppingPage(parent,config,callbacks)
%BUILDHOPPINGPAGE Hopping controls; draft selection stays in the application.
grid=uigridlayout(parent,[10 4]);
grid.RowHeight={24,24,24,24,24,28,28,28,42,28};
grid.RowSpacing=4;grid.ColumnWidth={90,'1x',90,'1x'};grid.Scrollable='on';
uilabel(grid,'Text','捷变频模式');
mode=uidropdown(grid,'Items',{'随机跳变（固定256点）','按码流顺序循环'}, ...
    'ItemsData',{'random','sequence'},'Value',config.hop_mode, ...
    'ValueChangedFcn',callbacks.Changed);
mode.Layout.Column=[2 4];
sourceLabel=uilabel(grid,'Text','频点来源');
source=uidropdown(grid,'Items',{'范围等间隔','自定义频点'}, ...
    'ItemsData',[false true],'Value',config.hop_custom_table, ...
    'ValueChangedFcn',callbacks.Changed);
source.Layout.Row=2;source.Layout.Column=[2 4];
spec={'hop_min_hz','最低 RF GHz',1e9; 'hop_max_hz','最高 RF GHz',1e9; ...
    'hop_point_count','范围点数',1; 'seed','随机种子',1};
fields=struct();labels=struct();units=struct();
for k=1:size(spec,1)
    key=spec{k,1};
    [fields.(key),labels.(key)]=radarlab.ui.numericField( ...
        grid,config,key,spec{k,2},spec{k,3},callbacks.Changed);
    units.(key)=spec{k,3};
end
uilabel(grid,'Text','幅度 0–1');
amplitude=uieditfield(grid,'numeric','Value',config.amplitude,'ValueChangedFcn',callbacks.Changed);
uilabel(grid,'Text','初相位 °');
phase=uieditfield(grid,'numeric','Value',config.phase_deg,'ValueChangedFcn',callbacks.Changed);
codesLabel=uilabel(grid,'Text','码流索引');
codes=uieditfield(grid,'text','Value',strjoin(string(config.codes),','), ...
    'ValueChangedFcn',callbacks.Changed);
codes.Layout.Row=6;codes.Layout.Column=[2 4];
frequenciesLabel=uilabel(grid,'Text','频点表 GHz');
frequencies=uieditfield(grid,'text','Value',char(strjoin(string(config.hop_custom_hz/1e9),',')), ...
    'Placeholder','如 6.5,7.25,9.1,11.5；索引从1开始','ValueChangedFcn',callbacks.Changed);
frequencies.Layout.Row=7;frequencies.Layout.Column=[2 4];
regenerate=uibutton(grid,'Text','生成/确认预期序列', ...
    'ButtonPushedFcn',@(~,~)callbacks.Act('regenerate'));
regenerate.Layout.Row=8;regenerate.Layout.Column=[1 4];
note=uilabel(grid,'Text','','WordWrap','on');note.Layout.Row=9;note.Layout.Column=[1 4];
showTable=uibutton(grid,'Text','查看前256次触发预测', ...
    'ButtonPushedFcn',@(~,~)callbacks.ShowTable());
showTable.Layout.Row=10;showTable.Layout.Column=[1 4];
view=struct('Grid',grid,'Mode',mode,'Source',source,'SourceLabel',sourceLabel, ...
    'Amplitude',amplitude,'Phase',phase,'Codes',codes,'CodesLabel',codesLabel, ...
    'Frequencies',frequencies,'FrequenciesLabel',frequenciesLabel, ...
    'Regenerate',regenerate,'Note',note,'ShowTable',showTable, ...
    'Fields',fields,'Labels',labels,'Units',units);
end
