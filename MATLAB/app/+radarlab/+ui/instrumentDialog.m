function view = instrumentDialog(controller, onApplied)
%INSTRUMENTDIALOG Edit instrument presets before applying them.
% Edits and JSON imports remain local drafts. Apply delegates validation,
% persistence and connection invalidation to Controller.setInstruments.
% Read/Load/Save/Apply also accept direct calls for offline GUI regression.
if nargin < 2
    onApplied = @()[];
end
existing = findall(groot, 'Type', 'figure', 'Tag', 'RadarLabInstrumentConfig');
for item = reshape(existing, 1, [])
    saved = item.UserData;
    if isstruct(saved) && isfield(saved, 'Controller') && ...
            isequal(saved.Controller, controller)
        view = saved;
        figure(item);
        return
    end
end

document = radarlab.InstrumentConfig.capture(controller.Instruments, controller.Config);
kinds = {'fpga', 'scope'};
titles = {'FPGA', '示波器'};
templates = struct();
selectedChannel = [];
groups = struct();
f = uifigure('Name', '仪器配置', 'Tag', 'RadarLabInstrumentConfig', ...
    'WindowStyle', 'modal', 'Visible', 'off');
f.CloseRequestFcn = @(~,~)delete(f);
owner = findall(groot, 'Type', 'figure', 'Tag', 'RadarLabPlatform');
if ~isempty(owner), owner = owner(1); end
canvas = radarlab.ui.fixedCanvas(f, [1040 700], owner);
layout = uigridlayout(canvas, [4 1]);
layout.RowHeight = {50, '1x', 44, 36};
layout.Padding = [12 10 12 10];
uilabel(layout, 'Text', ...
    '选择预设后可以直接修改参数。“应用并保存”才更新当前实验配置；不会连接、烧录或启动仪器。JSON 使用表内所示的标准单位。', ...
    'WordWrap', 'on');
tabs = uitabgroup(layout);

for n = 1:numel(kinds)
    kind = kinds{n};
    tab = uitab(tabs, 'Title', titles{n});
    if strcmp(kind, 'scope')
        page = uigridlayout(tab, [6 1]);
        page.RowHeight = {34, 42, '1x', 26, 150, 30};
    else
        page = uigridlayout(tab, [3 1]);
        page.RowHeight = {34, 42, '1x'};
    end
    heading = uigridlayout(page, [1 5]);
    heading.ColumnWidth = {50, '1x', 200, 105, 90};
    heading.Padding = [0 0 0 0];
    uilabel(heading, 'Text', '预设');
    choice = uidropdown(heading, 'Items', {'loading'}, ...
        'ValueChangedFcn', @(source,~)safe(@()selectProfile(kind, source.Value)));
    name = uieditfield(heading, 'text', 'Placeholder', '另存预设名称');
    uibutton(heading, 'Text', '另存为预设', ...
        'ButtonPushedFcn', @(~,~)safe(@()saveProfile(kind, name.Value)));
    uibutton(heading, 'Text', '删除预设', ...
        'ButtonPushedFcn', @(~,~)safe(@()deleteProfile(kind)));
    uilabel(page, 'Text', groupNote(kind), 'WordWrap', 'on');
    parameters = uitable(page, 'ColumnName', {'JSON 字段', '含义 / 单位', '值'}, ...
        'ColumnWidth', {245, 390, 'auto'}, 'RowName', [], ...
        'ColumnEditable', [false false true], ...
        'ColumnFormat', {'char', 'char', 'char'});
    groups.(kind) = struct('Tab', tab, 'Profile', choice, ...
        'Name', name, 'Parameters', parameters);
    if strcmp(kind, 'scope')
        parameters.CellEditCallback = @(~,event)safe(@()editScopeParameter(event));
        uilabel(page, 'Text', ...
            '其他通道设置：主信号通道使用上表的量程、偏置和输入耦合。');
        channelTable = uitable(page, ...
            'ColumnName', {'通道', '显示', '量程 V/div', '偏置 V', '输入耦合'}, ...
            'ColumnWidth', {80, 80, 160, 160, 'auto'}, 'RowName', [], ...
            'ColumnEditable', true(1, 5), ...
            'ColumnFormat', {'numeric', 'logical', 'numeric', 'numeric', {'DC50', 'DC', 'AC'}}, ...
            'CellSelectionCallback', @selectChannelRow);
        channelButtons = uigridlayout(page, [1 3]);
        channelButtons.Padding = [0 0 0 0];
        channelButtons.ColumnWidth = {120, 160, '1x'};
        uibutton(channelButtons, 'Text', '添加通道', ...
            'ButtonPushedFcn', @(~,~)safe(@addChannel));
        uibutton(channelButtons, 'Text', '移除选中通道', ...
            'ButtonPushedFcn', @(~,~)safe(@removeChannel));
        uilabel(channelButtons, 'Text', '只配置实际需要的通道；通道编号须与所选型号一致。');
        groups.scope.Channels = channelTable;
    end
end

status = uilabel(layout, 'Text', '当前为未提交的配置草稿。', 'WordWrap', 'on');
buttons = uigridlayout(layout, [1 6]);
buttons.Padding = [0 0 0 0];
buttons.ColumnWidth = {140, 140, 140, '1x', 140, 90};
importButton = uibutton(buttons, 'Text', '导入仪器 JSON', ...
    'ButtonPushedFcn', @(~,~)safe(@chooseImport));
exportButton = uibutton(buttons, 'Text', '导出仪器 JSON', ...
    'ButtonPushedFcn', @(~,~)safe(@chooseExport));
reloadButton = uibutton(buttons, 'Text', '从配置文件重载', ...
    'ButtonPushedFcn', @(~,~)safe(@reloadDraft));
uilabel(buttons, 'Text', '');
applyButton = uibutton(buttons, 'Text', '应用并保存', ...
    'ButtonPushedFcn', @(~,~)safe(@applyChanges));
uibutton(buttons, 'Text', '关闭', 'ButtonPushedFcn', @(~,~)delete(f));

view = struct('Figure', f, 'Controller', controller, 'Tabs', tabs, ...
    'Groups', groups, 'Status', status, ...
    'Buttons', struct('Apply', applyButton, 'Import', importButton, ...
        'Export', exportButton, 'Reload', reloadButton), ...
    'Read', @readDraft, 'Apply', @applyChanges, 'Load', @loadDraft, ...
    'Save', @saveDraft, 'Reload', @reloadDraft, ...
    'SelectProfile', @selectProfile, 'SaveProfile', @saveProfile, ...
    'DeleteProfile', @deleteProfile);
f.UserData = view;
renderAll();
f.Visible = 'on';

    function renderAll()
        for index = 1:numel(kinds)
            renderGroup(kinds{index});
        end

    end

    function renderGroup(kind)
        items = document.profiles.(kind);
        selected = find(strcmp({items.id}, document.active.(kind)), 1);
        labels = arrayfun(@(p)sprintf('%s [%s]', p.label, p.id), items, ...
            'UniformOutput', false);
        groups.(kind).Profile.ItemsData = {};
        groups.(kind).Profile.Items = labels;
        groups.(kind).Profile.ItemsData = {items.id};
        groups.(kind).Profile.Value = items(selected).id;
        groups.(kind).Name.Value = items(selected).label;
        templates.(kind) = items(selected).settings;
        groups.(kind).Parameters.Data = valueRows(items(selected).settings);
        if strcmp(kind, 'scope')
            modes = strtrim(strsplit(items(selected).settings.scope_input_modes, ','));
            groups.scope.Channels.ColumnFormat = {'numeric', 'logical', 'numeric', 'numeric', modes};
            groups.scope.Channels.Data = channelRows(items(selected).settings.scope_channel_settings);
            selectedChannel = [];
        end
    end

    function candidate = readGroup(candidate, kind)
        items = candidate.profiles.(kind);
        index = find(strcmp({items.id}, candidate.active.(kind)), 1);
        values = templates.(kind);
        rows = groups.(kind).Parameters.Data;
        for row = 1:size(rows, 1)
            key = rows{row, 1};
            values.(key) = parseValue(rows{row, 3}, templates.(kind).(key), key);
        end
        if strcmp(kind, 'scope')
            values.scope_channel_settings = readChannels(groups.scope.Channels.Data);
            values = moveSignalChannel(values, templates.scope.scope_signal_channel);
        end
        candidate.profiles.(kind)(index).settings = values;
    end

    function candidate = readDraft()
        candidate = document;
        for index = 1:numel(kinds)
            candidate = readGroup(candidate, kinds{index});
        end
        candidate = radarlab.InstrumentConfig.validate(candidate);

    end

    function selectProfile(kind, id)
        requireKind(kind);
        id = char(id);
        old = document.active.(kind);
        try
            assert(any(strcmp({document.profiles.(kind).id}, id)), ...
                'Radar:InstrumentInput', '找不到仪器预设：%s', id);
            document = readGroup(document, kind);
            document.active.(kind) = id;
            renderGroup(kind);
            status.Text = '已选择预设；点击“应用并保存”后生效。';
        catch failure
            groups.(kind).Profile.Value = old;
            rethrow(failure);
        end
    end

    function id = saveProfile(kind, label, id)
        requireKind(kind);
        label = strtrim(char(label));
        assert(~isempty(label), 'Radar:InstrumentInput', '请填写新预设名称。');
        if nargin < 3 || isempty(id)
            id = [kind '_' regexprep(radarlab.id(), '[^A-Za-z0-9_]', '_')];
        end
        id = char(id);
        edited = readGroup(document, kind);
        items = edited.profiles.(kind);
        assert(~any(strcmp({items.id}, id)), 'Radar:InstrumentInput', ...
            '预设标识已经存在：%s', id);
        item = items(strcmp({items.id}, edited.active.(kind)));
        item.id = id;
        item.label = label;
        candidate = document;
        candidate.profiles.(kind)(end+1) = item;
        candidate.active.(kind) = id;
        document = radarlab.InstrumentConfig.validate(candidate);
        renderGroup(kind);
        status.Text = '新预设已加入草稿；点击“应用并保存”后保留。';
    end

    function deleteProfile(kind, id)
        requireKind(kind);
        if nargin < 2, id = document.active.(kind); end
        items = document.profiles.(kind);
        assert(numel(items) > 1, 'Radar:InstrumentInput', '每类仪器至少保留一个预设。');
        index = find(strcmp({items.id}, char(id)));
        assert(isscalar(index), 'Radar:InstrumentInput', '找不到要删除的预设。');
        items(index) = [];
        document.profiles.(kind) = items;
        if strcmp(document.active.(kind), char(id))
            document.active.(kind) = items(1).id;
        end
        renderGroup(kind);
        status.Text = '预设已从草稿移除；配置文件在应用前保持原样。';
    end

    function loadDraft(path)
        candidate = radarlab.InstrumentConfig.read(path);
        document = candidate;
        for index = 1:numel(kinds)
            renderGroup(kinds{index});
        end
        status.Text = ['已导入仪器草稿：' char(path) '；点击“应用并保存”后生效。'];
    end

    function saveDraft(path)
        candidate = readDraft();
        radarlab.InstrumentConfig.write(path, candidate);
        document = candidate;
        for index = 1:numel(kinds)
            renderGroup(kinds{index});
        end
        status.Text = ['仪器 JSON 已导出：' char(path) '；未改变当前设备设置。'];
    end

    function reloadDraft()
        [candidate, ~] = radarlab.InstrumentConfig.load(controller.Root, controller.Config);
        document = candidate;
        renderAll();
        status.Text = '已从 instruments.json 重载草稿；点击“应用并保存”后生效。';
    end

    function applyChanges()
        candidate = readDraft();
        controller.setInstruments(candidate);
        document = controller.Instruments;
        renderAll();
        status.Text = '配置已应用并保存。需要更换连接的仪器，请在主界面重新连接；采集参数通过“应用采集设置”下发。';
        onApplied();
    end

    function chooseImport()
        [name, folder] = uigetfile('*.json', '导入仪器配置 JSON');
        if isequal(name, 0), return; end
        loadDraft(fullfile(folder, name));
    end

    function chooseExport()
        [name, folder] = uiputfile('*.json', '导出仪器配置 JSON', 'instruments.json');
        if isequal(name, 0), return; end
        saveDraft(fullfile(folder, name));
    end

    function selectChannelRow(~, event)
        if isempty(event.Indices)
            selectedChannel = [];
        else
            selectedChannel = event.Indices(1, 1);
        end
    end

    function editScopeParameter(event)
        rows = groups.scope.Parameters.Data;
        if strcmp(rows{event.Indices(1), 1}, 'scope_signal_channel')
            document = readGroup(document, 'scope');
            renderGroup('scope');
            status.Text = '主信号通道已切换，量程、偏置和耦合随实际通道保留；点击“应用并保存”后生效。';
        end
    end

    function addChannel()
        candidate = readGroup(document, 'scope');
        items = candidate.profiles.scope;
        settings = items(strcmp({items.id}, candidate.active.scope)).settings;
        rows = groups.scope.Channels.Data;
        used = settings.scope_signal_channel;
        if ~isempty(rows), used = [used cell2mat(rows(:, 1)).']; end
        available = setdiff(1:settings.scope_channel_count, used, 'stable');
        assert(~isempty(available), 'Radar:InstrumentInput', '所有可用通道已有设置。');
        coupling = strsplit(settings.scope_input_modes, ',');
        rows(end+1, :) = {available(1), false, settings.scope_scale_v, 0, strtrim(coupling{1})};
        groups.scope.Channels.Data = rows;
    end

    function removeChannel()
        rows = groups.scope.Channels.Data;
        assert(~isempty(selectedChannel) && selectedChannel <= size(rows, 1), ...
            'Radar:InstrumentInput', '请先选中要移除的通道行。');
        rows(selectedChannel, :) = [];
        groups.scope.Channels.Data = rows;
        selectedChannel = [];
    end

    function requireKind(kind)
        assert(ischar(kind) && ismember(kind, kinds), ...
            'Radar:InstrumentInput', '仪器类别必须为 fpga 或 scope。');
    end

    function safe(action)
        try
            action();
        catch failure
            status.Text = failure.message;
            uialert(f, failure.message, '配置未应用', 'Icon', 'error');
        end
    end
end

function rows = valueRows(values)
names = fieldnames(values);
names(ismember(names, {'scope_channel_settings','scope_attenuation'})) = [];
if isfield(values,'scope_model')
    derived = radarlab.InstrumentConfig.scopeDerivedFields(values.scope_model);
    if ~isempty(derived)
        defaults = radarlab.InstrumentConfig.scopeDefaults(values.scope_model);
        inherited = cellfun(@(name)isequaln(values.(name),defaults.(name)),derived);
        names(ismember(names,[derived(inherited) {'scope_model'}])) = [];
    end
end
rows = cell(numel(names), 3);
for index = 1:numel(names)
    key = names{index};
    rows(index, :) = {key, description(key), valueText(values.(key))};
end
end

function values = moveSignalChannel(values, previous)
% Keep physical-channel settings when changing which channel is analysed.
if values.scope_signal_channel == previous, return; end
rows = values.scope_channel_settings;
target = find([rows.channel] == values.scope_signal_channel);
old = struct('channel', previous, 'display', true, ...
    'scale_v', values.scope_scale_v, 'offset_v', values.scope_offset_v, ...
    'coupling', values.scope_impedance);
if isscalar(target)
    values.scope_scale_v = rows(target).scale_v;
    values.scope_offset_v = rows(target).offset_v;
    values.scope_impedance = rows(target).coupling;
    rows(target) = [];
end
if ~any([rows.channel] == previous)
    rows(end+1) = old;
end
[~, order] = sort([rows.channel]);
values.scope_channel_settings = rows(order);
end

function value = parseValue(text, template, key)
if ischar(text) || (isstring(text) && isscalar(text))
    text = char(text);
elseif isnumeric(text) && isscalar(text)
    text = sprintf('%.17g', text);
elseif islogical(text) && isscalar(text)
    text = valueText(text);
else
    error('Radar:InstrumentInput', '%s 需要单个可编辑值。', key);
end
if ischar(template) || isstring(template)
    value = strtrim(text);
elseif islogical(template) && isscalar(template)
    normalized = lower(strtrim(text));
    assert(ismember(normalized, {'true', 'false', '1', '0'}), ...
        'Radar:InstrumentInput', '%s 请填写 true 或 false。', key);
    value = ismember(normalized, {'true', '1'});
elseif isnumeric(template) && isscalar(template)
    value = str2double(text);
    assert(isreal(value) && isscalar(value) && isfinite(value), ...
        'Radar:InstrumentInput', '%s 请填写有限数值。', key);
else
    try
        value = jsondecode(text);
    catch
        error('Radar:InstrumentInput', '%s 请填写有效 JSON。', key);
    end
end
end

function text = valueText(value)
if ischar(value) || isstring(value)
    text = char(value);
elseif islogical(value) && isscalar(value)
    if value, text = 'true'; else, text = 'false'; end
elseif isnumeric(value) && isscalar(value)
    text = sprintf('%.17g', value);
else
    text = jsonencode(value);
end
end

function rows = channelRows(settings)
rows = cell(numel(settings), 5);
for index = 1:numel(settings)
    item = settings(index);
    rows(index, :) = {item.channel, logical(item.display), item.scale_v, item.offset_v, item.coupling};
end
end

function settings = readChannels(rows)
settings = struct('channel', {}, 'display', {}, 'scale_v', {}, 'offset_v', {}, 'coupling', {});
for index = 1:size(rows, 1)
    item = struct('channel', parseValue(rows{index, 1}, 1, 'channel'), ...
        'display', parseValue(rows{index, 2}, false, 'display'), ...
        'scale_v', parseValue(rows{index, 3}, 1, 'scale_v'), ...
        'offset_v', parseValue(rows{index, 4}, 0, 'offset_v'), ...
        'coupling', parseValue(rows{index, 5}, '', 'coupling'));
    settings(end+1) = item; %#ok<AGROW>
end
end

function text = groupNote(kind)
switch kind
    case 'fpga'
        text = '型号用于识别当前板卡；通讯驱动须与板端协议匹配。固件能力和配套版本由随包固件描述核对。';
    case 'scope'
        text = ['预设包含型号、能力和采集参数；主信号与触发/监视通道可分别指定。' ...
            '当前驱动使用直连倍率 scope_attenuation=1，不支持设置探头倍数。'];
end
end

function text = description(key)
names = { ...
    'fpga_model', '板卡型号 / 名称';
    'fpga_driver', '板端通讯驱动';
    'fpga_host', 'FPGA IP 地址或主机名';
    'fpga_port', 'TCP 端口';
    'fpga_timeout_s', '通信超时 / s';
    'scope_model', '示波器型号（与 IDN 回复一致）';
    'scope_driver', '示波器通讯驱动';
    'scope_host', '示波器 IP 地址或主机名';
    'scope_port', 'SCPI TCP 端口';
    'scope_serial', '指定序列号；留空不限定序列号';
    'scope_channel_count', '该型号的模拟通道数';
    'scope_nominal_bandwidth_hz', '型号标称带宽 / Hz';
    'scope_input_modes', '支持的输入耦合，以英文逗号分隔';
    'scope_clip_query', 'UXR ADC 削顶查询；DSOZ592A 应为 false';
    'scope_bandwidth_query', 'UXR ISIM 带宽查询；DSOZ592A 应为 false';
    'scope_signal_channel', '用于波形分析的主信号通道编号';
    'scope_monitor_channel', '外部输入触发监视通道编号';
    'scope_capture_ch2', '同时保存所选监视通道 / true 或 false';
    'scope_sample_rate_hz', '采样率 / Hz';
    'scope_auto_points', '自动存储深度 / true 或 false';
    'scope_points', '手动存储深度 / 点（自动为 false 时）';
    'scope_range_s', '总时间范围 / s（10 格）';
    'scope_position_s', '水平位置 / s';
    'scope_scale_v', '主信号通道量程 / V/div';
    'scope_offset_v', '主信号通道垂直偏置 / V';
    'scope_impedance', '主信号输入耦合：DC50、DC 或 AC';
    'scope_trigger_source', 'CHANNEL 或 AUX（AUX 不提供波形记录）';
    'scope_trigger_channel', 'CHANNEL 触发时的模拟通道编号';
    'scope_trigger_slope', '触发边沿：POSitive、NEGative、EITHer';
    'scope_trigger_sweep', '触发方式：TRIGgered 或 AUTO';
    'scope_trigger_hysteresis', '触发灵敏度：HSENsitivity / NORMal；留空沿用仪器设置';
    'scope_level_v', '触发电平 / V';
    'scope_timeout_s', '通信与等待采集超时 / s';
    'scope_max_block_bytes', '单个二进制波形块最大字节数';
    'scope_reference_plane', '测量位置：direct_dac 或 chassis_rf';
    'matlab', 'MATLAB 可执行文件路径';
    'xsdb', 'AMD XSDB 启动文件路径';
    'hw_server', 'AMD hw_server 启动文件路径';
    'java_home', 'MATLAB Java 运行环境目录';
    'legacy_state', '原有板卡启动历史目录';
    'expected_user_profile', '现有启动记录所属用户目录';
    'expected_computer_name', '现有启动记录所属电脑名称';
    'build_id', '配套固件构建标识';
    'source_commit', '原始源码版本记录'};
index = find(strcmp(names(:, 1), key), 1);
if isempty(index), text = key; else, text = names{index, 2}; end
end
