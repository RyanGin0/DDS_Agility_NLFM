classdef InstrumentConfig
    %INSTRUMENTCONFIG Shared instrument presets for the UI and JSON files.
    % Settings use the same names and SI units as Controller.Config. Loading,
    % selecting and saving a preset only changes local configuration; these
    % methods never connect to an instrument or apply hardware settings.
    methods (Static)
        function [document, config] = load(root, currentConfig)
            paths = radarlab.Paths.get(root);file = paths.instruments_config_file;
            if isfile(file)
                document = radarlab.InstrumentConfig.read(file);
                config = radarlab.InstrumentConfig.apply(document, currentConfig);
            else
                config = radarlab.InstrumentConfig.upgrade(currentConfig);
                document = radarlab.InstrumentConfig.create(config);
            end
        end

        function document = create(currentConfig)
            currentConfig = radarlab.InstrumentConfig.upgrade(currentConfig);
            document = struct('schema_version', 1, 'active', struct, 'profiles', struct);
            labels = struct('fpga', '当前 FPGA', 'scope', '当前示波器');
            for kind = {'fpga', 'scope'}
                key = kind{1};
                id = ['current_' key];
                settings = radarlab.InstrumentConfig.extract(currentConfig, key);
                document.active.(key) = id;
                document.profiles.(key) = struct('id', id, 'label', labels.(key), 'settings', settings);
            end
            for model = {'UXR0134A','DSOZ592A'}
                name = model{1};
                if strcmpi(currentConfig.scope_model,name)
                    document.profiles.scope(1).id = name;
                    document.profiles.scope(1).label = name;
                    document.active.scope = name;
                else
                    settings = radarlab.InstrumentConfig.scopeDefaults(name);
                    settings.scope_host = currentConfig.scope_host;
                    document.profiles.scope(end+1) = struct('id',name,'label',name,'settings',settings);
                end
            end
            document = radarlab.InstrumentConfig.validate(document);
        end

        function document = read(file)
            try
                document = jsondecode(fileread(file));
            catch failure
                error('Radar:InstrumentConfig', '无法读取仪器配置 JSON：%s', failure.message);
            end
            document = radarlab.InstrumentConfig.validate(document);
        end

        function write(file, document)
            document = radarlab.InstrumentConfig.validate(document);
            % Keep JSON lists as arrays even when there is only one preset.
            for kind = {'fpga', 'scope'}
                key = kind{1};
                rows = document.profiles.(key);
                if strcmp(key, 'scope')
                    for index = 1:numel(rows)
                        settings = radarlab.InstrumentConfig.compactScopeSettings(rows(index).settings);
                        if isfield(settings,'scope_channel_settings')
                            settings.scope_channel_settings = num2cell(settings.scope_channel_settings);
                        end
                        rows(index).settings = settings;
                    end
                end
                document.profiles.(key) = num2cell(rows);
            end
            radarlab.AtomicFile.writeJson(file, document);
        end

        function save(root, document)
            document = radarlab.InstrumentConfig.validate(document);
            paths = radarlab.Paths.get(root);folder = fileparts(paths.instruments_config_file);
            if ~isfolder(folder)
                [ok, message] = mkdir(folder);
                assert(ok, 'Radar:InstrumentConfig', '无法创建配置目录：%s', message);
            end
            radarlab.InstrumentConfig.write(paths.instruments_config_file, document);
        end

        function document = validate(document)
            assert(isstruct(document) && isscalar(document) && ...
                all(isfield(document, {'schema_version', 'active', 'profiles'})), ...
                'Radar:InstrumentConfig', '仪器配置需要 schema_version、active 和 profiles。');
            assert(isnumeric(document.schema_version) && isscalar(document.schema_version) && ...
                isequal(double(document.schema_version), 1), ...
                'Radar:InstrumentConfig', '仪器配置仅支持 schema_version=1。');
            assert(isstruct(document.active) && isscalar(document.active) && ...
                isstruct(document.profiles) && isscalar(document.profiles), ...
                'Radar:InstrumentConfig', 'active 和 profiles 必须是单个 JSON 对象。');
            for section = {'active','profiles'}
                if isfield(document.(section{1}),'awg'),document.(section{1})=rmfield(document.(section{1}),'awg');end
            end
            for kind = {'fpga', 'scope'}
                key = kind{1};
                assert(isfield(document.active, key) && isfield(document.profiles, key), ...
                    'Radar:InstrumentConfig', '仪器配置缺少 %s。', key);
                selected = radarlab.InstrumentConfig.text(document.active.(key), 'active', false);
                rows = document.profiles.(key);
                if iscell(rows) && ~isempty(rows) && all(cellfun(@(v)isstruct(v) && isscalar(v), rows))
                    rows = [rows{:}];
                end
                assert(isstruct(rows) && ~isempty(rows) && isvector(rows) && ...
                    all(isfield(rows, {'id', 'label', 'settings'})), ...
                    'Radar:InstrumentConfig', '%s 预设须为非空列表，每项包含 id、label 和 settings。', key);
                rows = reshape(rows, 1, []);
                for index = 1:numel(rows)
                    rows(index).id = radarlab.InstrumentConfig.text(rows(index).id, 'id', false);
                    assert(~isempty(regexp(rows(index).id, '^[A-Za-z0-9][A-Za-z0-9_.-]*$', 'once')), ...
                        'Radar:InstrumentConfig', '预设 id 请使用英文字母、数字、下划线或连字符。');
                    rows(index).label = radarlab.InstrumentConfig.text(rows(index).label, 'label', false);
                    if strcmp(key,'scope')
                        rows(index).settings = radarlab.InstrumentConfig.expandScopePreset(rows(index).settings);
                    end
                    rows(index).settings = radarlab.InstrumentConfig.validateSettings(key, rows(index).settings);
                end
                ids = {rows.id};
                assert(numel(unique(ids)) == numel(ids), 'Radar:InstrumentConfig', '%s 预设 id 不能重复。', key);
                assert(any(strcmp(ids, selected)), 'Radar:InstrumentConfig', ...
                    'active.%s 指定的预设 %s 不存在。', key, selected);
                document.active.(key) = selected;
                document.profiles.(key) = rows;
            end
        end

        function config = apply(document, currentConfig)
            document = radarlab.InstrumentConfig.validate(document);
            config = radarlab.InstrumentConfig.upgrade(currentConfig);
            for kind = {'fpga', 'scope'}
                key = kind{1};
                rows = document.profiles.(key);
                index = find(strcmp({rows.id}, document.active.(key)), 1);
                settings = rows(index).settings;
                names = fieldnames(settings);
                for field = 1:numel(names)
                    config.(names{field}) = settings.(names{field});
                end
            end
        end

        function document = capture(document, currentConfig)
            % Update only the selected presets; other benches remain unchanged.
            document = radarlab.InstrumentConfig.validate(document);
            currentConfig = radarlab.InstrumentConfig.upgrade(currentConfig);
            for kind = {'fpga', 'scope'}
                key = kind{1};
                rows = document.profiles.(key);
                index = find(strcmp({rows.id}, document.active.(key)), 1);
                rows(index).settings = radarlab.InstrumentConfig.extract(currentConfig, key);
                document.profiles.(key) = rows;
            end
        end

        function names = fields(kind)
            % The list is shared by JSON validation and the instrument editor.
            switch char(kind)
                case 'fpga'
                    names = {'fpga_model','fpga_driver','fpga_host','fpga_port','fpga_timeout_s'};
                case 'scope'
                    names = {'scope_model','scope_driver','scope_host','scope_port','scope_serial', ...
                        'scope_timeout_s','scope_channel_count','scope_nominal_bandwidth_hz', ...
                        'scope_input_modes','scope_clip_query','scope_bandwidth_query', ...
                        'scope_signal_channel','scope_monitor_channel','scope_capture_ch2', ...
                        'scope_reference_plane','scope_sample_rate_hz','scope_auto_points', ...
                        'scope_points','scope_range_s','scope_position_s','scope_scale_v', ...
                        'scope_offset_v','scope_impedance','scope_attenuation', ...
                        'scope_trigger_source','scope_trigger_channel','scope_trigger_slope','scope_trigger_sweep','scope_trigger_hysteresis', ...
                        'scope_level_v','scope_max_block_bytes','scope_channel_settings'};
                otherwise
                    error('Radar:InstrumentConfig', '未知仪器类型：%s', char(kind));
            end
        end

        function settings = validateSettings(kind, settings)
            names = radarlab.InstrumentConfig.fields(kind);
            assert(isstruct(settings) && isscalar(settings), ...
                'Radar:InstrumentConfig', '%s.settings 必须是单个 JSON 对象。', char(kind));
            if strcmp(kind,'scope') && ~isfield(settings,'scope_trigger_source')
                settings.scope_trigger_source = 'CHANNEL'; % Legacy JSON used an analog channel.
            end
            if strcmp(kind,'scope') && ~isfield(settings,'scope_trigger_hysteresis')
                settings.scope_trigger_hysteresis = ''; % Empty preserves the instrument setting.
            end
            missing = setdiff(names, fieldnames(settings));
            unknown = setdiff(fieldnames(settings), names);
            assert(isempty(missing), 'Radar:InstrumentConfig', ...
                '%s.settings 缺少字段：%s', char(kind), strjoin(missing, ', '));
            assert(isempty(unknown), 'Radar:InstrumentConfig', ...
                '%s.settings 包含未知字段：%s', char(kind), strjoin(unknown, ', '));
            switch char(kind)
                case 'fpga'
                    settings.fpga_model = radarlab.InstrumentConfig.text(settings.fpga_model, 'fpga_model', false);
                    settings.fpga_driver = radarlab.InstrumentConfig.text(settings.fpga_driver, 'fpga_driver', false);
                    assert(strcmp(settings.fpga_driver, 'lab2_cwq2'), ...
                        'Radar:InstrumentConfig', '当前 FPGA 驱动为 lab2_cwq2；不同协议需要对应驱动。');
                    settings.fpga_host = radarlab.InstrumentConfig.host(settings.fpga_host, 'fpga_host');
                    radarlab.InstrumentConfig.number(settings.fpga_port, 'fpga_port', 1, 65535, true);
                    radarlab.InstrumentConfig.positive(settings.fpga_timeout_s, 'fpga_timeout_s');
                case 'scope'
                    settings = radarlab.InstrumentConfig.validateScope(settings);
            end
            settings = orderfields(settings, names);
        end

        function config = upgrade(config)
            % Add new instrument fields without overwriting a saved value.
            assert(isstruct(config) && isscalar(config), ...
                'Radar:InstrumentConfig', '仪器参数必须属于单个配置结构体。');
            additions = struct();
            names = fieldnames(config);
            config = rmfield(config,names(startsWith(names,'awg_')));
            additions.fpga_model = 'RFSoC LAB2 / CWQ2';
            additions.fpga_driver = 'lab2_cwq2';
            additions.fpga_timeout_s = 5;
            additions.scope_trigger_hysteresis = '';
            names = fieldnames(additions);
            for index = 1:numel(names)
                name = names{index};
                if ~isfield(config, name)
                    config.(name) = additions.(name);
                end
            end
            scopeFields = {'scope_driver','scope_channel_count','scope_nominal_bandwidth_hz', ...
                'scope_input_modes','scope_clip_query','scope_bandwidth_query','scope_signal_channel', ...
                'scope_monitor_channel','scope_auto_points','scope_channel_settings','scope_offset_v', ...
                'scope_trigger_source','scope_trigger_sweep','scope_max_block_bytes'};
            if ~all(isfield(config, scopeFields))
                model = 'UXR0134A';
                if isfield(config, 'scope_model')
                    model = config.scope_model;
                end
                additions = radarlab.InstrumentConfig.scopeDefaults(model,config);
                for index = 1:numel(scopeFields)
                    name = scopeFields{index};
                    if ~isfield(config, name)
                        config.(name) = additions.(name);
                    end
                end
            end
            if isempty(config.scope_channel_settings)
                config.scope_channel_settings = radarlab.InstrumentConfig.emptyChannels();
            end
        end

        function settings = scopeDefaults(model,preset)
            % All built-in model capabilities come from the driver descriptor.
            descriptor = radarlab.InstrumentConfig.scopeDescriptor(struct('profile',model));
            rows = radarlab.InstrumentConfig.emptyChannels();
            signalChannel = descriptor.signal_channel;
            if nargin > 1 && isfield(preset,'scope_signal_channel')
                signalChannel = preset.scope_signal_channel;
            end
            for channel = 1:descriptor.channel_count
                if isequal(channel,signalChannel), continue; end
                scale = 1;
                if ismember(channel, [2 4]), scale = 0.2; end
                rows(end+1) = struct('channel',channel,'display',channel==4, ...
                    'scale_v',scale,'offset_v',0,'coupling',descriptor.input_modes{1}); %#ok<AGROW>
            end
            settings = struct('scope_model',descriptor.model,'scope_driver',descriptor.driver, ...
                'scope_channel_count',descriptor.channel_count, ...
                'scope_nominal_bandwidth_hz',descriptor.nominal_bandwidth_hz, ...
                'scope_input_modes',strjoin(descriptor.input_modes,','), ...
                'scope_clip_query',descriptor.clip_query, ...
                'scope_bandwidth_query',descriptor.bandwidth_query, ...
                'scope_signal_channel',signalChannel,'scope_monitor_channel',min(2,descriptor.channel_count), ...
                'scope_trigger_source','CHANNEL','scope_trigger_channel',min(4,descriptor.channel_count), ...
                'scope_auto_points',true,'scope_channel_settings',rows, ...
                'scope_port',5025,'scope_serial','','scope_timeout_s',20, ...
                'scope_capture_ch2',false,'scope_reference_plane','direct_dac', ...
                'scope_sample_rate_hz',16e9,'scope_range_s',200e-6,'scope_position_s',80e-6, ...
                'scope_scale_v',.05,'scope_offset_v',0,'scope_impedance',descriptor.input_modes{1}, ...
                'scope_attenuation',1,'scope_trigger_slope','NEGative','scope_trigger_sweep','TRIGgered', ...
                'scope_trigger_hysteresis','','scope_level_v',-.019,'scope_max_block_bytes',256*1024*1024);
            if strcmpi(model,'DSOZ592A')
                settings.scope_trigger_source='AUX';
                settings.scope_sample_rate_hz=40e9;
            end
            settings.scope_points=radarlab.InstrumentConfig.estimatedPoints(settings);
        end

        function names = scopeDerivedFields(model)
            names = {};
            if any(strcmpi(model,{'UXR0134A','DSOZ592A'}))
                names = {'scope_driver','scope_channel_count','scope_nominal_bandwidth_hz', ...
                    'scope_input_modes','scope_clip_query','scope_bandwidth_query','scope_attenuation'};
            end
        end

    end

    methods (Static, Access=private)
        function result = expandScopePreset(settings)
            result = settings;
            if ~isstruct(settings) || ~isscalar(settings) || ~isfield(settings,'scope_model'),return,end
            model = upper(radarlab.InstrumentConfig.text(settings.scope_model,'scope_model',false));
            if isempty(radarlab.InstrumentConfig.scopeDerivedFields(model)),return,end
            result = radarlab.InstrumentConfig.scopeDefaults(model,settings);
            names = setdiff(fieldnames(settings),{'scope_model'});
            for k = 1:numel(names)
                name = names{k};result.(name) = settings.(name);
            end
            % Existing full presets without a source used an analog trigger.
            if ~isfield(settings,'scope_trigger_source') && isfield(settings,'scope_channel_count') && ...
                    isfield(settings,'scope_trigger_channel')
                result.scope_trigger_source = 'CHANNEL';
            end
            if ~isfield(settings,'scope_points')
                result.scope_points = radarlab.InstrumentConfig.estimatedPoints(result);
            end
        end

        function settings = compactScopeSettings(settings)
            derived = radarlab.InstrumentConfig.scopeDerivedFields(settings.scope_model);
            if isempty(derived),return,end
            defaults = radarlab.InstrumentConfig.scopeDefaults(settings.scope_model);
            defaults.scope_points = radarlab.InstrumentConfig.estimatedPoints(settings);
            names = setdiff(fieldnames(defaults),{'scope_model','scope_serial'});
            omit = cellfun(@(name)isequaln(settings.(name),defaults.(name)),names);
            settings = rmfield(settings,names(omit));
        end

        function points = estimatedPoints(settings)
            rate = settings.scope_sample_rate_hz;span = settings.scope_range_s;
            radarlab.InstrumentConfig.positive(rate,'scope_sample_rate_hz');
            radarlab.InstrumentConfig.positive(span,'scope_range_s');
            points = max(128,round(rate*span));
        end

        function settings = extract(config, kind)
            names = radarlab.InstrumentConfig.fields(kind);
            assert(all(isfield(config, names)), 'Radar:InstrumentConfig', ...
                '当前配置缺少 %s 仪器字段。', kind);
            settings = struct;
            for index = 1:numel(names)
                settings.(names{index}) = config.(names{index});
            end
            settings = radarlab.InstrumentConfig.validateSettings(kind, settings);
        end

        function s = validateScope(s)
            s.scope_model = radarlab.InstrumentConfig.text(s.scope_model, 'scope_model', false);
            s.scope_driver = radarlab.InstrumentConfig.text(s.scope_driver, 'scope_driver', false);
            s.scope_host = radarlab.InstrumentConfig.host(s.scope_host, 'scope_host');
            s.scope_serial = radarlab.InstrumentConfig.text(s.scope_serial, 'scope_serial', true);
            p = struct('profile',s.scope_model,'driver',s.scope_driver, ...
                'channel_count',s.scope_channel_count,'nominal_bandwidth_hz',s.scope_nominal_bandwidth_hz, ...
                'input_modes',s.scope_input_modes,'clip_query',s.scope_clip_query, ...
                'bandwidth_query',s.scope_bandwidth_query,'signal_channel',s.scope_signal_channel);
            try
                descriptor = radarlab.InstrumentConfig.scopeDescriptor(p);
            catch failure
                error('Radar:InstrumentConfig', '示波器型号/能力配置无效：%s', failure.message);
            end
            s.scope_input_modes = strjoin(descriptor.input_modes, ',');
            s.scope_clip_query = descriptor.clip_query;
            s.scope_bandwidth_query = descriptor.bandwidth_query;
            s.scope_model = descriptor.model;
            for name = {'scope_capture_ch2','scope_auto_points'}
                s.(name{1}) = radarlab.InstrumentConfig.boolean(s.(name{1}), name{1});
            end
            radarlab.InstrumentConfig.number(s.scope_port, 'scope_port', 1, 65535, true);
            for name = {'scope_timeout_s','scope_sample_rate_hz','scope_range_s','scope_scale_v'}
                radarlab.InstrumentConfig.positive(s.(name{1}), name{1});
            end
            pointsLimit=2^31-1;
            if ~s.scope_auto_points,pointsLimit=descriptor.manual_points_limit;end
            radarlab.InstrumentConfig.number(s.scope_points, 'scope_points', 128, pointsLimit, true);
            radarlab.InstrumentConfig.number(s.scope_max_block_bytes, 'scope_max_block_bytes', 1, 2^31-1, true);
            for name = {'scope_monitor_channel','scope_trigger_channel'}
                radarlab.InstrumentConfig.number(s.(name{1}), name{1}, 1, s.scope_channel_count, true);
            end
            for name = {'scope_position_s','scope_offset_v','scope_level_v'}
                radarlab.InstrumentConfig.number(s.(name{1}), name{1}, -Inf, Inf, false);
            end
            assert(isnumeric(s.scope_attenuation) && isscalar(s.scope_attenuation) && s.scope_attenuation == 1, ...
                'Radar:InstrumentConfig', '当前驱动只支持直连倍率 scope_attenuation=1。');
            s.scope_impedance = upper(radarlab.InstrumentConfig.text(s.scope_impedance, 'scope_impedance', false));
            assert(ismember(s.scope_impedance, descriptor.input_modes), ...
                'Radar:InstrumentConfig', '主信号通道输入模式不在 scope_input_modes 中。');
            s.scope_reference_plane = radarlab.InstrumentConfig.text(s.scope_reference_plane, 'scope_reference_plane', false);
            assert(ismember(s.scope_reference_plane, {'direct_dac','chassis_rf'}), ...
                'Radar:InstrumentConfig', 'scope_reference_plane 应为 direct_dac 或 chassis_rf。');
            s.scope_trigger_slope = radarlab.InstrumentConfig.choice(s.scope_trigger_slope, ...
                {'POSitive','NEGative','EITHer'}, 'scope_trigger_slope');
            s.scope_trigger_sweep = radarlab.InstrumentConfig.choice(s.scope_trigger_sweep, ...
                {'TRIGgered','AUTO'}, 'scope_trigger_sweep');
            s.scope_trigger_hysteresis = radarlab.InstrumentConfig.text(s.scope_trigger_hysteresis,'scope_trigger_hysteresis',true);
            if ~isempty(s.scope_trigger_hysteresis)
                s.scope_trigger_hysteresis = radarlab.InstrumentConfig.choice(s.scope_trigger_hysteresis, ...
                    {'NORMal','HSENsitivity'},'scope_trigger_hysteresis');
            end
            s.scope_trigger_source = radarlab.InstrumentConfig.choice(s.scope_trigger_source, ...
                {'CHANNEL','AUX'}, 'scope_trigger_source');
            if s.scope_capture_ch2
                assert(s.scope_monitor_channel ~= s.scope_signal_channel, ...
                    'Radar:InstrumentConfig', '启用辅助监视时，监视通道不能与主信号通道相同。');
            end
            rows = s.scope_channel_settings;
            if isempty(rows), rows = radarlab.InstrumentConfig.emptyChannels(); end
            if iscell(rows) && all(cellfun(@(v)isstruct(v) && isscalar(v), rows))
                rows = [rows{:}];
            end
            required = {'channel','display','scale_v','offset_v','coupling'};
            assert(isstruct(rows) && all(isfield(rows, required)) && ...
                numel(fieldnames(rows)) == numel(required), ...
                'Radar:InstrumentConfig', 'scope_channel_settings 行需要 channel/display/scale_v/offset_v/coupling。');
            rows = reshape(rows, 1, []);
            for index = 1:numel(rows)
                row = rows(index);
                radarlab.InstrumentConfig.number(row.channel, 'channel', 1, s.scope_channel_count, true);
                assert(row.channel ~= s.scope_signal_channel, 'Radar:InstrumentConfig', ...
                    '主信号通道使用 scope_scale_v/offset_v/impedance，不要在附加通道表重复定义。');
                row.display = radarlab.InstrumentConfig.boolean(row.display, 'display');
                radarlab.InstrumentConfig.positive(row.scale_v, 'scale_v');
                radarlab.InstrumentConfig.number(row.offset_v, 'offset_v', -Inf, Inf, false);
                row.coupling = upper(radarlab.InstrumentConfig.text(row.coupling, 'coupling', false));
                assert(ismember(row.coupling, descriptor.input_modes), ...
                    'Radar:InstrumentConfig', '附加通道 CH%d 的输入模式不受此配置支持。', row.channel);
                rows(index) = row;
            end
            assert(numel(unique([rows.channel])) == numel(rows), ...
                'Radar:InstrumentConfig', '附加通道表不能重复定义同一通道。');
            s.scope_channel_settings = orderfields(rows, required);
            if strcmpi(s.scope_model,'DSOZ592A')
                [~,trigger] = radarlab.scopeTrigger(s);
                active = [s.scope_signal_channel trigger [rows([rows.display]).channel]];
                if s.scope_capture_ch2,active(end+1)=s.scope_monitor_channel;end
                maximum = 80e9;
                if isequal(unique(active),1),maximum=160e9;end
                assert(s.scope_sample_rate_hz<=maximum,'Radar:InstrumentConfig', ...
                    'DSOZ592A 当前通道配置最高支持 %.0f GSa/s。',maximum/1e9);
            end
        end

        function descriptor = scopeDescriptor(settings)
            % defaults() also works when the caller has added only app/.
            if isempty(which('waveform.scopeProfile'))
                previousPath = path;
                cleanup = onCleanup(@()path(previousPath)); %#ok<NASGU>
                appRoot = fileparts(fileparts(mfilename('fullpath')));
                paths = radarlab.Paths.get(appRoot);addpath(paths.matlab_source_dir);
            end
            descriptor = waveform.scopeProfile(settings);
        end

        function value = text(value, name, allowEmpty)
            assert((ischar(value) && (isrow(value) || isempty(value))) || ...
                (isstring(value) && isscalar(value) && ~ismissing(value)), ...
                'Radar:InstrumentConfig', '%s 必须是单个文本值。', name);
            value = strtrim(char(value));
            assert(~any(ismember(value, [char(0), char(10), char(13)])) && ...
                (allowEmpty || ~isempty(value)), ...
                'Radar:InstrumentConfig', '%s 不能为空或包含换行。', name);
        end

        function value = host(value, name)
            value = radarlab.InstrumentConfig.text(value, name, false);
            valid = ~isempty(regexp(value, '^[A-Za-z0-9][A-Za-z0-9.\-]*$', 'once'));
            if ~isempty(regexp(value, '^[0-9.]+$', 'once'))
                octets = str2double(strsplit(value, '.'));
                valid = numel(octets)==4 && all(isfinite(octets) & octets>=0 & octets<=255 & octets==fix(octets));
            end
            assert(valid, 'Radar:InstrumentConfig', '%s 请填写 IPv4 或主机名，不含协议前缀和端口。', name);
        end

        function value = boolean(value, name)
            assert((islogical(value) || isnumeric(value)) && isreal(value) && ...
                isscalar(value) && isfinite(value) && ismember(value, [0 1]), ...
                'Radar:InstrumentConfig', '%s 应为 true 或 false。', name);
            value = logical(value);
        end

        function number(value, name, minimum, maximum, integer)
            valid = isnumeric(value) && isreal(value) && isscalar(value) && isfinite(value);
            assert(valid && value>=minimum && value<=maximum && (~integer || value==fix(value)), ...
                'Radar:InstrumentConfig', '%s 数值无效或超出允许范围。', name);
        end

        function positive(value, name)
            radarlab.InstrumentConfig.number(value, name, 0, Inf, false);
            assert(value>0, 'Radar:InstrumentConfig', '%s 必须大于零。', name);
        end

        function value = choice(value, choices, name)
            value = radarlab.InstrumentConfig.text(value, name, false);
            index = find(strcmpi(value, choices), 1);
            assert(~isempty(index), 'Radar:InstrumentConfig', '%s 可选值：%s。', name, strjoin(choices, ', '));
            value = choices{index};
        end

        function rows = emptyChannels()
            rows = struct('channel',{},'display',{},'scale_v',{},'offset_v',{},'coupling',{});
        end
    end
end
