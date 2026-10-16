function out = waveform_controller(action, cfg)
%DDS_LAB Simple user controls over the current V1 MATLAB/TCP interface.
% cfg = waveform_controller('preset','nlfm'); waveform_controller('preview',cfg);
% waveform_controller('generate',cfg); waveform_controller('stop',cfg);
% Sessions are retained per host/port/build in this MATLAB process.
% generate = validate -> HELLO -> STOP -> Nyquist/readback -> LOAD_APPLY.
% LOAD_APPLY starts output; no second START is sent. No mutation is retried.
persistent records
if isempty(records), records = containers.Map('KeyType','char','ValueType','any'); end
if nargin == 0, action = 'help'; end
action = lower(string(action));
if ~isscalar(action), error('DDSLab:Action','操作必须是单个名称。'); end
if action == "help"
    fprintf(['waveform_controller(''preset'',''nlfm'')   生成可编辑配置\n' ...
        'preview/offline              编译检查 + 波形参数预览\n' ...
        'generate/apply               停波、设置 Nyquist、下发并开始出波\n' ...
        'load                         停波、设置 Nyquist、加载并保持停止\n' ...
        'start / stop                 启动已加载计划 / 安全停止\n' ...
        'connect / status             核对固件 / 查询当前状态\n' ...
        'getcaps                       查询设备实际能力及协议版本\n' ...
        'scope_connect / capture      查询示波器 / 保存已有采集\n' ...
        '实验室版: nlfm/nlfm500（二次频率，每路500us）, lfm/quality/stitch,\n' ...
        '当前固件要求 ABI00030003；模式切换须停止、重新预装、启动。\n']);
    out = []; return
end
if nargin < 2, error('DDSLab:Config','需要配置 cfg；可先调用 waveform_controller(''preset'',''nlfm'')。'); end
if ismember(action,["switch","switch_profile","switch_group","measure_switch","arm","disarm"])
    error('DDSLab:RemovedMode','波形组捷变已移除，请使用多频点 CW 捷变频。');
end
if action == "preset", out = preset(cfg); return; end
if ~isstruct(cfg) || ~isscalar(cfg), error('DDSLab:Config','cfg 必须是单个结构体。'); end
if action == "offline", action = "preview"; end
if action == "apply", action = "generate"; end
if action == "load_profiles", action = "load"; end
allowed = ["preview","generate","load","start","stop","connect","status","getcaps", ...
    "scope_connect","capture"];
if ~ismember(action,allowed), error('DDSLab:Action','未知操作 %s；使用 waveform_controller(''help'') 查看。',action); end
% This gate must precede generate/load's STOP and Nyquist side effects.
waveform.requireBuildIdentity(cfg,action);
ui = struct('plot',true,'verbose',true);
if isfield(cfg,'ui')
    for name = {'plot','verbose'}
        if isfield(cfg.ui,name{1}), ui.(name{1}) = cfg.ui.(name{1}); end
        validateattributes(ui.(name{1}),{'logical'},{'scalar'});
    end
    if isfield(cfg.ui,'preview_axes')
        ui.preview_axes=cfg.ui.preview_axes;
        assert(numel(ui.preview_axes)==2 && all(isgraphics(ui.preview_axes)) && ...
            all(arrayfun(@(h)isa(h,'matlab.graphics.axis.Axes') || isa(h,'matlab.ui.control.UIAxes'),ui.preview_axes)), ...
            'DDSLab:PreviewAxes','需要两个有效的预览坐标轴。');
    end
    cfg = rmfield(cfg,'ui');
end
out = struct('operation',action,'state','LOCAL','hardware_or_rf_acceptance',false);
if ismember(action,["preview","generate","load"]) && ~isfield(cfg,'compensation')
    cfg.compensation = strcmp(cfg.mode,'LFM_QUALITY');
end
if action == "preview"
    [out.packet,out.preview] = waveform.compile(cfg);
    out.parameters = parameterTable(cfg,out.preview);
    if ui.verbose, printParameters(cfg,out.parameters); end
    if ui.plot
        if isfield(ui,'preview_axes'),out.figure=plotPreview(cfg,out.preview,ui.preview_axes);
        else,out.figure=plotPreview(cfg,out.preview);end
    end
    out.summary = '离线编译通过；图中显示实际调度时间、命令频率及数字幅度预览。';
    if ui.verbose, fprintf('%s\n',out.summary); end
    return
end
if ismember(action,["scope_connect","capture"])
    cfg.operation = action; out = waveform.run(cfg);
    out.summary = '示波器操作完成；FPGA 波形未改变。';
    if ui.verbose, fprintf('%s\n',out.summary); end
    return
end
key = endpoint(cfg);
if isKey(records,key), record = records(key);
else, record = struct('session',[],'plan_cfg',[],'pending_cfg',[]); end
if ~isempty(record.session) && record.session.unknown && ~ismember(action,["connect","status","stop"])
    error('DDSLab:UnknownOutcome','上一操作结果未知。先执行 status 核对，或显式 stop；不要直接重发。');
end
if ismember(action,["generate","load"])
    % All waveform validation finishes before the first device request.
    [out.packet,out.preview] = waveform.compile(cfg);
    out.parameters = parameterTable(cfg,out.preview);
    if ui.verbose, printParameters(cfg,out.parameters); end
elseif action == "start" && (isempty(record.plan_cfg) || isempty(record.session.plan))
    error('DDSLab:NoPlan','当前 MATLAB 会话没有已加载计划。先执行 load，再执行 start。');
end
out.steps = {};
if action == "status"
    % Verify firmware identity even for a fresh status-only call.
    reply = invoke('connect');
    out = finish(reply); return
end
reply = invoke('connect');
if action == "connect" || action=="getcaps", out = finish(reply); return; end
if record.session.unknown && action ~= "stop"
    out = finish(reply); return
end
switch action
    case {"generate","load"}
        reply = invoke('stop');
        if ~confirmed(reply), out = finish(reply); return; end
        % Nyquist invalidates retained storage on the production adapter.
        % Forget the previous plan before sending, including on lost replies.
        record.session.plan = uint8([]); record.session.pending_plan = uint8([]);
        record.plan_cfg = []; record.pending_cfg = [];
        if bitand(out.steps{1}.hello.capabilities,uint32(8)) == 0
            records(key) = record;
            error('DDSLab:NyquistCapability','固件不支持 Nyquist 设置；保持停止。');
        end
        tx = record.session.transaction;
        if tx == intmax('uint32'), error('DDSLab:Identity','Transaction ID 已耗尽。'); end
        record.session.transaction = tx + uint32(1);
        record.session.unknown = true; record.session.pending_operation = uint32(0);
        records(key) = record; % Persist uncertain state BEFORE this write.
        try
            nyquist = waveform.nyquist(cfg,cfg.dac.nyquist,tx);
        catch err
            out.state = 'UNKNOWN'; out.error = err.message;
            out.summary = 'Nyquist 设置未得到可信确认；未下发波形。请显式 stop 后核对。';
            if ui.verbose, fprintf('%s\n%s\n',out.summary,err.message); end
            return
        end
        record.session.unknown = false; records(key) = record;
        out.steps{end+1} = nyquist;
        record.pending_cfg = cfg; records(key) = record;
        if action == "generate", reply = invoke('apply');
        else, reply = invoke('load_profiles'); end
    case "start", reply = invoke('start');
    case "stop", reply = invoke('stop');
end
out = finish(reply);

    function reply = invoke(operation)
        current = cfg; current.operation = operation;
        [reply,record.session] = waveform.run(current,record.session);
        if isempty(record.session.plan), record.plan_cfg = []; end
        if ~record.session.unknown && ~isempty(record.pending_cfg)
            if (ismember(string(operation),["apply","load_profiles"]) && confirmed(reply)) || ...
                    (isfield(reply,'resolved_operation') && reply.resolved_error == 0)
                record.plan_cfg = record.pending_cfg;
            end
            record.pending_cfg = [];
        end
        records(key) = record;
        out.steps{end+1} = reply;
    end
    function result = finish(reply)
        out.reply = reply;
        if isfield(reply,'receipt'),out.receipt=reply.receipt;out.received=reply.received;end
        if isfield(reply,'state')
            out.state = reply.state;
        elseif record.session.unknown
            out.state = 'UNKNOWN';
        else
            out.state = 'READ_ONLY';
        end
        if confirmed(reply)
            % A follow-up diagnostic must not revoke a validated terminal ACK.
            try
                after = invoke('status'); out.status = after.status;
                if isfield(after,'receipt'),out.receipt=after.receipt;out.received=after.received;end
            catch diagnostic
                out.status_error = diagnostic.message;
            end
        elseif isfield(reply,'status')
            out.status = reply.status;
        end
        out.unknown_outcome = record.session.unknown;
        % Confirmed local submission, not a reverse readout of all PL parameters.
        out.loaded_cfg = record.plan_cfg;
        out.pending_cfg = record.pending_cfg;
        out.summary = describe(action,out);
        if ui.verbose, fprintf('%s\n',out.summary); end
        result = out;
    end
end

function cfg = preset(name)
name = lower(string(name));
if ~isscalar(name), error('DDSLab:Preset','案例必须是单个名称。'); end
switch name
    case {"nlfm","nlfm500"}, cfg = waveform.example('NLFM_DEMO');
    case {"stitch","lfm","quality","cw","mixed","reverse","timing","amplitude","slow","zero"}
        cfg = waveform.example('LFM_QUALITY');
        cfg.compensation = name == "quality"; % Raw LFM presets explicitly opt out.
    otherwise, error('DDSLab:Preset','未知案例 %s；使用 waveform_controller(''help'') 查看。',name);
end
switch name
    case "nlfm500"
        cfg.pri_us=1000;cfg.ch(1).width_us=500;cfg.ch(2).width_us=500;cfg.ch(2).delay_us=500;
        cfg.dac.nyquist=[1 2];cfg.ch(2).start_MHz=5600;cfg.ch(2).stop_MHz=4800;
        cfg.ch(1).shape='quadratic';cfg.ch(2).shape='quadratic';
    case "stitch"
        cfg.pri_us=1000;cfg.ch(1).width_us=500;cfg.ch(2).width_us=500;cfg.ch(2).delay_us=400;
        cfg.ch(1).start_MHz=100;cfg.ch(1).stop_MHz=100+800*500/900;
        cfg.ch(2).start_MHz=100+800*400/900;cfg.ch(2).stop_MHz=900;
        m=struct('logical_channel',0,'physical_port','declared DAC0','nyquist_zone',1, ...
            'rf_offset_hz',0,'frequency_sign',1,'phase_sign',1,'phase_offset_rad',0);
        mapping=struct('schema','LFM-FINAL-MAP-1','phase_reference','dac_frame','sample_rate_hz',6.4e9,'word_rate_hz',400e6, ...
            'reference_plane','declared combined DAC plane','link_id','declared-user-stitch','ch',[m m]);
        mapping.ch(2).logical_channel=1;mapping.ch(2).physical_port='declared DAC1';
        target=struct('kind','LFM','start_hz',100e6,'stop_hz',900e6,'duration_s',900e-6, ...
            'origin_s',0,'phase0_rad',0,'reference_plane',mapping.reference_plane);
        cfg.stitch=struct('enabled',true,'mapping',mapping,'target',target);
    case {"cw","zero"}
        for c = 1:2
            cfg.ch(c).kind = 'CW'; cfg.ch(c).start_MHz = 300+200*c;
            cfg.ch(c).stop_MHz = cfg.ch(c).start_MHz;
            if name == "zero", cfg.ch(c).amplitude = 0; end
        end
    case "mixed"
        cfg.ch(2).kind = 'CW'; cfg.ch(2).start_MHz = 700; cfg.ch(2).stop_MHz = 700;
    case "reverse"
        for c = 1:2
            pair = [cfg.ch(c).start_MHz cfg.ch(c).stop_MHz];
            cfg.ch(c).start_MHz = pair(2); cfg.ch(c).stop_MHz = pair(1);
        end
    case "timing"
        cfg.ch(1).width_us = 10; cfg.ch(2).width_us = 10; cfg.ch(2).delay_us = 25;
    case "amplitude", cfg.ch(1).amplitude = .25; cfg.ch(2).amplitude = .5;
    case "slow", cfg.pri_us = 80;
end
cfg.ui = struct('plot',true,'verbose',true);
cfg.schema=3; % Presets select the current sample-aligned waveform feature set.
cfg.lab=struct('enabled',true); % Exact ABI00030003; no silent capability fallback.
if isfield(cfg.fpga,'expected_build_id'),cfg.fpga=rmfield(cfg.fpga,'expected_build_id');end
for c=1:2,cfg.ch(c).advance_ps=0;cfg.ch(c).phase_trim_deg=0;end
if ismember(name,["nlfm","nlfm500"])
    cfg.pri_us=1000;cfg.ch(1).width_us=500;cfg.ch(2).width_us=500;cfg.ch(2).delay_us=500;
elseif ismember(name,["lfm","quality"])
    cfg.pri_us=1000;cfg.ch(1).width_us=500;cfg.ch(2).width_us=500;cfg.ch(2).delay_us=500;
end
end

function key = endpoint(cfg)
if ~isfield(cfg,'fpga') || ~all(isfield(cfg.fpga,{'host','port'}))
    error('DDSLab:Connection','需要 fpga.host 和 port。');
end
host = strtrim(string(cfg.fpga.host));
if ~isscalar(host) || strlength(host) == 0, error('DDSLab:Connection','请填写板卡 IP。'); end
validateattributes(cfg.fpga.port,{'numeric'},{'scalar','integer','>=',1,'<=',65535});
if isfield(cfg.fpga,'expected_build_id')
    validateattributes(cfg.fpga.expected_build_id,{'numeric'},{'scalar','integer','>=',0,'<=',4294967295});
    key=sprintf('%s:%u:%08X',lower(host),cfg.fpga.port,cfg.fpga.expected_build_id);
else
    version='00030001';if isfield(cfg,'lab') && cfg.lab.enabled,version='00030003';end
    key=sprintf('%s:%u:V108-%s',lower(host),cfg.fpga.port,version);
end
end

function ok = confirmed(reply)
ok = isfield(reply,'state') && strcmp(reply.state,'CONFIRMED');
end

function text = describe(action,out)
receiptText='';
if isfield(out,'receipt') && ~isempty(out.receipt) && out.receipt.received
    receiptText=sprintf('PS已接收操作%u（%s）；接收不等于预装或出波。',out.receipt.operation_id,out.receipt.basis);
    if strcmp(out.receipt.outcome,'REJECTED'),receiptText=[receiptText ' 该操作被拒绝。'];end
end
if strcmp(out.state,'UNKNOWN')
    text = [receiptText '操作结果未知；执行 status 或 stop，禁止自动重发。']; return
elseif strcmp(out.state,'REJECTED')
    text = [receiptText sprintf('设备拒绝操作，状态码 %u。',out.reply.response.status_code)]; return
end
switch action
    case "generate", text = '波形已下发并收到启动确认。';
    case "load", text = '波形已加载并保持停止；执行 start 开始输出。';
    case "start", text = '已启动此前加载的计划；当前编辑参数需 generate 才会生效。';
    case "stop", text = '安全停止已确认。';
    otherwise, text = '已核对固件并读取设备状态。';
end
if isfield(out,'status')
    s = out.status; states = {'STOPPED','RUNNING','RESOLVING','FAULT'};
    index = double(s.run_state)+1;
    if index >= 1 && index <= numel(states), state = states{index}; else, state = 'UNKNOWN'; end
    if isfield(s,'preloaded') && ~s.preloaded
        text = '已读取设备状态；计划未预装或已失效，出波前须停止并重新预装。';
    elseif isfield(s,'effective') && s.effective
        text = [text ' 当前配置已生效。'];
    elseif isfield(s,'preloaded') && s.preloaded
        text = [text ' 当前配置已预装，尚未出波。'];
    end
    text = sprintf('%s 状态=%s，mode=%u，plan=0x%08X，apply_count=%u。', ...
        text,state,s.mode,s.plan_id,s.apply_count);
end
text=[receiptText text];
end

function rows = parameterTable(cfg,report)
groups = groupsOf(cfg);
data = cell(2*numel(groups),17);
for g = 1:numel(groups)
    for c = 1:2
        p = groups(g).ch(c); shape = '';
        if strcmp(p.kind,'NLFM')
            if isfield(p,'shape') && ~isempty(p.shape), shape = p.shape;
            else, shape = cfg.nlfm.shape; end
        end
        kind=p.kind;startMHz=p.start_MHz;stopMHz=p.stop_MHz;rfStartMHz=NaN;rfStopMHz=NaN;
        advance=0;if isfield(p,'advance_ps'),advance=p.advance_ps;end
        rfPhaseTrim=0;if isfield(p,'phase_trim_deg') && ~isempty(p.phase_trim_deg),rfPhaseTrim=p.phase_trim_deg;end
        scheduled=p.delay_us;residual=0;
        if nargin>=2 && isfield(report,'profiles')
            row=report.profiles(2*g-2+c);
            if isfield(row,'start_sample'),scheduled=row.start_sample/6400;end
            if isfield(row,'residual_advance_ps'),residual=str2double(row.residual_advance_ps);end
            if isfield(row,'dac_start_hz')
                startMHz=str2double(row.dac_start_hz)/1e6;stopMHz=str2double(row.dac_end_hz)/1e6;
            end
            if isfield(row,'target_kind')
                kind=row.target_kind;shape=row.target_shape;
                startMHz=str2double(row.dac_start_hz)/1e6;stopMHz=str2double(row.dac_end_hz)/1e6;
                rfStartMHz=str2double(row.rf_start_hz)/1e6;rfStopMHz=str2double(row.rf_end_hz)/1e6;
            end
        end
        enabled=true;if isfield(p,'enabled'),enabled=p.enabled;end
        data(2*g-2+c,:) = {groups(g).id,c,kind,shape,startMHz,stopMHz, ...
            p.width_us,p.delay_us,p.amplitude,p.phase_deg,advance,scheduled,residual,rfStartMHz,rfStopMHz,rfPhaseTrim,enabled};
    end
end
rows = cell2table(data,'VariableNames',{'Profile','Channel','Kind','Shape','Start_MHz', ...
    'Stop_MHz','Width_us','Delay_us','Amplitude','Phase_deg','Advance_ps','ScheduledStart_us','ResidualAdvance_ps', ...
    'TargetRFStart_MHz','TargetRFStop_MHz','RFPhaseTrim_deg','Enabled'});
end

function groups = groupsOf(cfg)
groups = struct('id',1,'ch',cfg.ch);
end

function printParameters(cfg,rows)
fprintf('模式=%s，补偿=%d，PRI=%g us，重复率=%g Hz，Nyquist=[%d %d]\n', ...
    cfg.mode,cfg.compensation,cfg.pri_us,1e6/cfg.pri_us,cfg.dac.nyquist);
if isfield(cfg,'schema') && cfg.schema==3
    fprintf('相位参考=dac_frame：实际DAC帧t_emit=0；不代表与独立外部LO绝对时刻锁定。\n');
end
disp(rows);
end

function fig = plotPreview(cfg,report,targetAxes)
% Display ideal user trajectories, not a decimated GHz carrier or RF evidence.
embedded=nargin>=3;
if embedded
    frequency=targetAxes(1);envelope=targetAxes(2);fig=ancestor(frequency,'figure');
    cla(frequency);cla(envelope);
else
owned = findall(groot,'Type','figure','Tag','DDSLabPreview');
if isempty(owned), fig = figure('Name','DDS 波形参数预览','Tag','DDSLabPreview');
else, fig = owned(1); clf(fig); end
layout = tiledlayout(fig,2,1); frequency = nexttile(layout); envelope = nexttile(layout);
end
hold(frequency,'on'); hold(envelope,'on'); groups = groupsOf(cfg);
for g = 1:numel(groups)
    for c = 1:2
        p = groups(g).ch(c);u=linspace(0,1,501);local=p.width_us*u;
        start=p.delay_us;residual=0;
        if isfield(report,'profiles')
            row=report.profiles(2*g-2+c);
            if isfield(row,'start_sample'),start=row.start_sample/6400;end
            if isfield(row,'residual_advance_ps'),residual=str2double(row.residual_advance_ps)/1e6;end
            if isfield(row,'sample_count'),local=(row.sample_count-1)/6400*u;end
        end
        time=start+local;u=(local+residual)/p.width_us;
        switch string(p.kind)
            case "CW", f = repmat(p.start_MHz,size(u));
            case "LFM", f = p.start_MHz+(p.stop_MHz-p.start_MHz)*u;
            case "NLFM"
                if isfield(p,'shape') && ~isempty(p.shape), shape = string(p.shape);
                else, shape = string(cfg.nlfm.shape); end
                if shape ~= "quadratic",error('DDSLab:Shape','本版仅支持二次频率NLFM。');end
                f = p.start_MHz+(p.stop_MHz-p.start_MHz)*u.^2;
        end
        a=repmat(p.amplitude,size(u));weight=ones(size(u));
        if isfield(cfg,'stitch') && cfg.stitch.enabled
            if isfield(groups(g),'target') && ~isempty(groups(g).target),target=groups(g).target;
            else,target=cfg.stitch.target;end
            tau=p.delay_us+local+residual;
            if isfield(row,'weight_start_s'),tau=str2double(row.weight_start_s)*1e6+local;end
            tu=tau*1e-6-target.origin_s;
            tf=target.start_hz+(target.stop_hz-target.start_hz)*tu/target.duration_s;
            if isfield(target,'kind') && strcmp(target.kind,'NLFM')
                if ~strcmp(target.shape,'quadratic'),error('DDSLab:Shape','本版仅支持二次频率NLFM。');end
                tf=target.start_hz+(target.stop_hz-target.start_hz)*(tu/target.duration_s).^2;
            end
            map=cfg.stitch.mapping.ch(c);f=(tf-map.rf_offset_hz)/map.frequency_sign/1e6;
            if isfield(row,'weight_overlap_s')
                bounds=str2double(string(row.weight_overlap_s))*1e6;left=bounds(1);right=bounds(2);
            else
                pair=report.profiles(2*g-1:2*g);left=max([pair.start_sample])/6400;
                right=min([pair.start_sample]+[pair.sample_count])/6400;
            end
            z=min(1,max(0,(tau-left)/(right-left)));smooth=3*z.^2-2*z.^3;
            if c==1,weight=1-smooth;else,weight=smooth;end
        end
        if isfield(report,'quality')
            q=report.quality.channels{c};index=min(double(q.lut_length),floor(local*400/double(q.lut_hold_cycles))+1);
            code=bitshift(q.lut_entries(index),-16);a=reshape(double(code)/65536,size(u));a(code==65535)=1;
        end
        if isfield(report,'lab_compact') && report.lab_compact && isfield(row,'frequency_fit_error_bound_hz')
            % Display the actual Q60 frequency sequence from serialized differences.
            sample=min(row.sample_count-2,floor(local*6400));compiled=zeros(size(sample));
            for segment=reshape(row.segments,1,[])
                left=segment.start_word*16;right=(segment.start_word+segment.length_words)*16;
                selected=sample>=left & sample<right;n=sample(selected)-left;
                ph=double(segment.phase);
                compiled(selected)=(ph(2)+n*ph(3)+n.*(n-1)/2*ph(4))*6.4e9/2^60/1e6;
            end
            f=compiled;
        end
        labelKind=p.kind;if isfield(report,'profiles'),labelKind=row.kind;end
        shownChannel=c;if embedded,shownChannel=c-1;end
        a=a.*weight;label=sprintf('P%d / CH%d / %s',groups(g).id,shownChannel,labelKind);
        if embedded
            label=sprintf('CH%d / %s',shownChannel,labelKind);
            if numel(groups)>1,label=sprintf('组%d / %s',groups(g).id,label);end
        end
        if isfield(p,'enabled') && ~p.enabled,a(:)=0;label=[label ' / 禁用（轨迹仅供参考）'];end
        plot(frequency,time,f,'DisplayName',label);
        plot(envelope,[time(1) time time(end)+1/6400],[0 a 0],'DisplayName',label);
    end
end
xlabel(frequency,'时间 / us'); ylabel(frequency,'DAC 理想频率 / MHz');
if isfield(report,'lab_compact') && report.lab_compact,ylabel(frequency,'DAC 编译频率 / MHz');end
xlabel(envelope,'时间 / us'); ylabel(envelope,'数字幅度比例');
xlim(frequency,[0 cfg.pri_us]); xlim(envelope,[0 cfg.pri_us]); ylim(envelope,[0 1.05]);
grid(frequency,'on'); grid(envelope,'on'); legend(frequency,'show','Location','best');
if embedded
    title(frequency,sprintf('编译频率轨迹 · PRI %g us',cfg.pri_us));
    title(envelope,'数字幅度包络（离线预览）');
else
title(layout,sprintf('%s · PRI %g us · 理想参数预览',cfg.mode,cfg.pri_us));
if isfield(report,'phase_reference')
    subtitle(layout,'相位参考：实际DAC帧 t_{emit}=0；外部LO绝对时刻未绑定');
end
end
end
