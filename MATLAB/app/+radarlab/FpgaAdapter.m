classdef FpgaAdapter < handle
%FPGAADAPTER FPGA protocol selection, status receipts over Ethernet.
% A failed command retires local evidence. STOP remains callable using the
% last selected endpoint; state-changing commands are never retried here.
properties (SetAccess=private)
    Root
    Cfg=struct
    Connected=false
    LastStatus=struct
    IsHop=false
    Busy=false
end
properties
    Progress=[]
end
properties (Access=private)
    WaveformCommand=@waveform_controller
    HopCommand=@cw_hop_control
    WaitService=@radarlab.waitFpgaService
    Generation=uint64(0)
end
methods
    function obj=FpgaAdapter(root,commands)
        obj.Root=char(root);
        % Optional deterministic protocol gateways are for offline tests.
        if nargin>1
            assert(isstruct(commands) && isscalar(commands) && ...
                all(isfield(commands,{'waveform','hop','wait'})), ...
                'RadarLab:Gateway','FPGA 网关必须包含 waveform/hop/wait 回调。');
            names={'waveform','hop','wait'};
            for k=1:numel(names)
                validateattributes(commands.(names{k}),{'function_handle'},{'scalar'});
            end
            obj.WaveformCommand=commands.waveform;
            obj.HopCommand=commands.hop;
            obj.WaitService=commands.wait;
        end
    end

    function configureEndpoint(obj,settings)
        guard=obj.beginOperation(); %#ok<NASGU>
        cfg=radarlab.deviceConfig(obj.Root,settings);
        obj.validateEndpoint(cfg);
        obj.Generation=obj.Generation+1;
        obj.Cfg=cfg;
        obj.invalidate();
        obj.IsHop=false;
    end

    function out=connect(obj,settings)
        guard=obj.beginOperation(); %#ok<NASGU>
        obj.Generation=obj.Generation+1;
        generation=obj.Generation;
        obj.invalidate();
        obj.IsHop=false;
        cfg=radarlab.deviceConfig(obj.Root,settings);
        obj.validateEndpoint(cfg);
        obj.Cfg=cfg;
        obj.WaitService(cfg.fpga.host,cfg.fpga.port,8);
        obj.checkGeneration(generation);
        try
            out=obj.WaveformCommand('connect',obj.Cfg);
            obj.checkGeneration(generation);
            out=obj.checked(out);
        catch original
            obj.checkGeneration(generation);
            if strcmp(original.identifier,'Waveform:Firmware') || radarlab.isTransientConnectionError(original)
                rethrow(original);
            end
            % Read-only discovery of an existing CWQ2 plan. No STOP on connect.
            try
                out=obj.checked(obj.HopCommand('connect',obj.Cfg));
                obj.checkGeneration(generation);
                assert(isfield(out.status,'mode') && isequal(double(out.status.mode),3), ...
                    'RadarLab:Mode','当前状态不是 CWQ2。');
                obj.IsHop=true;
            catch
                if obj.Generation==generation,obj.invalidate();end
                rethrow(original);
            end
        end
        obj.checkGeneration(generation);
        obj.LastStatus=out.status;
        obj.Connected=true;
    end

    function disconnect(obj)
        % The protocol uses bounded sockets per exchange. No STOP is implied.
        obj.Generation=obj.Generation+1;
        obj.invalidate();
    end

    function out=preload(obj,compiled)
        assert(obj.Connected,'RadarLab:Disconnected','FPGA 未连接。');
        guard=obj.beginOperation(); %#ok<NASGU>
        generation=obj.Generation;
        assert(isstruct(compiled) && isscalar(compiled) && isfield(compiled,'cfg'), ...
            'RadarLab:Compiled','缺少有效的编译配置。');
        cfg=compiled.cfg;
        obj.validateEndpoint(cfg);
        cfg.ui=struct('plot',false,'verbose',false);
        assert(strcmp(cfg.fpga.host,obj.Cfg.fpga.host) && cfg.fpga.port==obj.Cfg.fpga.port, ...
            'RadarLab:Endpoint','设备地址已修改，请重新连接。');
        waveform.requireBuildIdentity(cfg,'load');
        assert(cfg.fpga.expected_build_id==obj.Cfg.fpga.expected_build_id, ...
            'RadarLab:FirmwareProfile','编译版本与已连接的 FPGA 不同，请重新连接并生成预览。');
        try
            if obj.IsHop && ~isfield(cfg,'cw_sequence')
                stopped=obj.checked(obj.HopCommand('stop',obj.Cfg));
                obj.checkGeneration(generation);
                assert(~obj.running(stopped.status),'RadarLab:StopUnknown', ...
                    '离开捷变频前未确认停止。');
            end
            % Keep the correct protocol route even if LOAD has an unknown result.
            obj.Cfg=cfg;
            obj.IsHop=isfield(cfg,'cw_sequence');
            if obj.IsHop
                out=obj.HopCommand('load',cfg,@(message)obj.reportProgress(message,generation));
            else
                out=obj.WaveformCommand('load',cfg);
            end
            obj.checkGeneration(generation);
            out=obj.checked(out);
            assert(isfield(out.status,'preloaded') && obj.flag(out.status.preloaded) && ...
                ~obj.running(out.status),'RadarLab:Load','未确认预加载并停止状态。');
            obj.LastStatus=out.status;
        catch failure
            if obj.Generation==generation,obj.invalidate();end
            rethrow(failure);
        end
    end

    function out=start(obj)
        assert(obj.Connected,'RadarLab:Disconnected','FPGA 未连接。');
        guard=obj.beginOperation(); %#ok<NASGU>
        generation=obj.Generation;
        try
            out=obj.command('start',generation);
            assert(obj.running(out.status),'RadarLab:Start','未确认硬件启动状态。');
        catch failure
            if obj.Generation==generation,obj.invalidate();end
            rethrow(failure);
        end
    end

    function out=stop(obj)
        % Deliberately no Connected/Busy guard: emergency STOP must remain usable.
        obj.Generation=obj.Generation+1;
        generation=obj.Generation;
        try
            out=obj.command('stop',generation);
            assert(~obj.running(out.status),'RadarLab:StopUnknown', ...
                '停止命令未确认，FPGA 输出状态未知。');
        catch failure
            if obj.Generation==generation,obj.invalidate();end
            rethrow(failure);
        end
    end

    function out=status(obj)
        guard=obj.beginOperation(); %#ok<NASGU>
        out=obj.command('status',obj.Generation);
    end
end
methods (Access=private)
    function guard=beginOperation(obj)
        assert(~obj.Busy,'RadarLab:FpgaBusy','FPGA 已有正在执行的操作。');
        obj.Busy=true;
        guard=onCleanup(@()obj.finishOperation());
    end
    function finishOperation(obj),obj.Busy=false;end
    function reportProgress(obj,message,generation)
        obj.checkGeneration(generation);
        if ~isempty(obj.Progress),obj.Progress(message);end
        obj.checkGeneration(generation);
    end
    function checkGeneration(obj,generation)
        assert(obj.Generation==generation,'RadarLab:Cancelled', ...
            'FPGA 操作已被停止、断开或新事务替代，原回执已丢弃。');
    end
    function invalidate(obj)
        obj.Connected=false;
        obj.LastStatus=struct;
    end
    function out=command(obj,action,generation)
        assert(~isempty(fieldnames(obj.Cfg)),'RadarLab:Disconnected', ...
            '没有已选择的 FPGA 地址。');
        try
            if obj.IsHop,out=obj.HopCommand(action,obj.Cfg);
            else,out=obj.WaveformCommand(action,obj.Cfg);end
            obj.checkGeneration(generation);
            out=obj.checked(out);
            obj.LastStatus=out.status;
        catch failure
            if obj.Generation==generation,obj.invalidate();end
            rethrow(failure);
        end
    end
    function out=checked(obj,out)
        assert(isstruct(out) && isscalar(out),'RadarLab:StatusUnknown','设备回执必须为标量结构。');
        if isfield(out,'error'),error('RadarLab:Hardware','%s',string(out.error));end
        if isfield(out,'unknown_outcome')
            assert(~obj.flag(out.unknown_outcome),'RadarLab:Unknown', ...
                '设备操作结果未知，禁止自动重试。');
        end
        if isfield(out,'state')
            assert(isscalar(string(out.state)) && ~ismember(string(out.state),["UNKNOWN","REJECTED"]), ...
                'RadarLab:Rejected','设备拒绝操作或结果未知。');
        end
        assert(isfield(out,'status') && isstruct(out.status) && isscalar(out.status), ...
            'RadarLab:StatusUnknown','命令可能已接受，但状态回读失败。');
        st=out.status;
        for name={'hardware_fault','fault','hardware_running','running','preloaded','output_may_be_active'}
            if isfield(st,name{1}),obj.flag(st.(name{1}));end
        end
        if isfield(st,'hardware_fault')
            assert(~obj.flag(st.hardware_fault),'RadarLab:Fault','硬件报告故障。');
        end
        if isfield(st,'fault')
            assert(~obj.flag(st.fault),'RadarLab:Fault','跳频硬件报告故障。');
        end
        obj.running(st); % A receipt without a usable running flag is not evidence.
        if isfield(st,'running')
            assert(isfield(st,'fault'),'RadarLab:StatusUnknown','CWQ2 回执缺少 fault 字段。');
            if isfield(st,'hardware_running')
                assert(obj.flag(st.running)==obj.flag(st.hardware_running), ...
                    'RadarLab:StatusUnknown','设备运行标志相互矛盾。');
            end
            st.hardware_running=obj.flag(st.running);
            st.hardware_fault=obj.flag(st.fault);
            st.output_may_be_active=obj.flag(st.running);
        end
        out.status=st;
    end
    function yes=running(obj,st)
        if isfield(st,'running'),yes=obj.flag(st.running);
        elseif isfield(st,'hardware_running'),yes=obj.flag(st.hardware_running);
        else
            assert(isfield(st,'run_state') && isnumeric(st.run_state) && ...
                isreal(st.run_state) && isscalar(st.run_state) && ...
                isfinite(st.run_state) && ismember(st.run_state,0:3), ...
                'RadarLab:StatusUnknown','设备运行状态无效。');
            yes=st.run_state~=0;
        end
    end
    function yes=flag(~,value)
        assert((isnumeric(value) || islogical(value)) && isreal(value) && ...
            isscalar(value) && isfinite(value) && ismember(value,[0 1]), ...
            'RadarLab:StatusUnknown','设备状态标志必须为标量 0 或 1。');
        yes=logical(value);
    end
    function validateEndpoint(~,cfg)
        assert(isstruct(cfg) && isscalar(cfg) && isfield(cfg,'fpga') && ...
            isstruct(cfg.fpga) && isscalar(cfg.fpga) && ...
            all(isfield(cfg.fpga,{'host','port'})),'RadarLab:Endpoint','缺少 FPGA 地址。');
        host=cfg.fpga.host;
        assert((ischar(host) && isrow(host) && ~isempty(host)) || ...
            (isstring(host) && isscalar(host) && ~ismissing(host) && strlength(host)>0), ...
            'RadarLab:Endpoint','FPGA 主机地址必须为单个非空文本值。');
        assert(isempty(regexp(char(host),'[\s\x00]','once')), ...
            'RadarLab:Endpoint','FPGA 主机地址包含空白或控制字符。');
        validateattributes(cfg.fpga.port,{'numeric'}, ...
            {'real','scalar','finite','integer','>=',1,'<=',65535});
    end
end
end
