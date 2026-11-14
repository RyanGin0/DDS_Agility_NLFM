classdef ScopeAdapter < handle
%SCOPEADAPTER Own one SCPI stream and its acquisition evidence.
% Any incomplete exchange retires the stream. Operations are serialized;
% cancellation can always interrupt and invalidates the operation generation.
properties (SetAccess=private)
    Root
    Cfg=struct
    Connected=false
    Client=[]
    Identity=''
    CaptureId=''
    Armed=false
    Complete=false
    Cancelled=false
    LastSettings=struct
    Busy=false
end
properties (Access=private)
    ClientFactory=@tcpclient
    Generation=uint64(0)
    InFlight=false
end
methods
    function obj=ScopeAdapter(root,clientFactory)
        obj.Root=char(root);
        if nargin>1
            validateattributes(clientFactory,{'function_handle'},{'scalar'});
            obj.ClientFactory=clientFactory;
        end
    end

    function out=connect(obj,settings)
        cfg=radarlab.deviceConfig(obj.Root,settings,false);
        cfg=obj.validateConfig(cfg);
        guard=obj.beginOperation(); %#ok<NASGU>
        obj.disconnect();
        generation=obj.Generation;
        obj.Cfg=cfg;
        p=cfg.scope;
        try
            obj.Client=obj.ClientFactory(p.host,p.port,'Timeout',p.timeout_s,'ConnectTimeout',p.timeout_s);
            configureTerminator(obj.Client,'LF');
            out=waveform.scope(obj.transportConfig(),'connect');
            out.bandwidth=obj.readBandwidth();
            obj.checkGeneration(generation);
            out.evidence_kind='measured';
            obj.Identity=out.identity;
            obj.Connected=true;
        catch failure
            obj.retire();
            rethrow(failure);
        end
    end

    function disconnect(obj)
        obj.retire();
        obj.Cancelled=false;
    end

    function out=readSettings(obj)
        obj.requireConnected();
        guard=obj.beginOperation(); %#ok<NASGU>
        generation=obj.Generation;
        obj.LastSettings=struct;
        try
            out=waveform.scope(obj.transportConfig(),'settings');
            obj.checkGeneration(generation);
            out.evidence_kind='measured';
            obj.LastSettings=out.settings;
        catch failure
            obj.retire();
            rethrow(failure);
        end
    end

    function out=apply(obj,settings)
        obj.requireConnected();
        cfg=radarlab.deviceConfig(obj.Root,settings,false);
        cfg=obj.validateConfig(cfg);
        assert(strcmp(cfg.scope.host,obj.Cfg.scope.host) && ...
            cfg.scope.port==obj.Cfg.scope.port && ...
            strcmp(cfg.scope.profile,obj.Cfg.scope.profile) && ...
            strcmp(obj.serial(cfg.scope),obj.serial(obj.Cfg.scope)), ...
            'RadarLab:Endpoint','示波器地址或身份已修改，请重新连接。');
        guard=obj.beginOperation(); %#ok<NASGU>
        generation=obj.Generation;
        obj.Cfg=cfg;
        obj.Armed=false;
        obj.Complete=false;
        obj.CaptureId='';
        obj.LastSettings=struct;
        try
            obj.Client.Timeout=cfg.scope.timeout_s;
            out=waveform.scope(obj.transportConfig(),'apply');
            out.bandwidth=obj.readBandwidth();
            obj.checkGeneration(generation);
            out.evidence_kind='measured';
            out.settings.bandwidth=out.bandwidth;
            obj.LastSettings=out.settings;
        catch failure
            obj.retire();
            rethrow(failure);
        end
    end

    function out=arm(obj,captureId)
        obj.requireConnected();
        if nargin<2,captureId=radarlab.id();end
        captureId=obj.captureIdentifier(captureId);
        guard=obj.beginOperation(); %#ok<NASGU>
        generation=obj.Generation;
        obj.CaptureId=captureId;
        obj.Armed=false;
        obj.Complete=false;
        obj.Cancelled=false;
        try
            assert(obj.bit(':STOP;*OPC?'),'RadarLab:ScopeStop','示波器停止未确认。');
            obj.bit(':ADER?');
            obj.bit(':AER?');
            if obj.Cfg.scope.clip_query
                obj.write(':ACQuire:ADC:CLIPped:CLEar');
            end
            obj.write(':SINGle');
            started=tic;
            armed=false;
            while toc(started)<obj.Cfg.scope.timeout_s
                obj.checkGeneration(generation);
                if obj.bit(':AER?'),armed=true;break;end
                drawnow;
                obj.checkGeneration(generation);
                pause(.03);
            end
            obj.checkGeneration(generation);
            if ~armed
                obj.cancel();
                error('RadarLab:ArmTimeout','示波器未报告新的武装事件，未启动 FPGA。');
            end
            waveform.scopeErrors(obj.query(':SYSTem:ERRor?'));
            obj.checkGeneration(generation);
            obj.Armed=true;
            out=struct('capture_id',obj.CaptureId,'armed',true, ...
                'evidence','fresh AER=1 after SINGLE');
        catch failure
            obj.Armed=false;
            obj.Complete=false;
            % A completed semantic rejection does not imply stream corruption.
            % Transport methods already retire incomplete exchanges.
            rethrow(failure);
        end
    end

    function yes=isComplete(obj)
        obj.requireConnected();
        assert(obj.Armed,'RadarLab:ScopeNotArmed','本次采集尚未武装或已取消。');
        guard=obj.beginOperation(); %#ok<NASGU>
        generation=obj.Generation;
        if obj.Complete,yes=true;return;end
        yes=obj.bit(':ADER?');
        if yes
            assert(obj.bit('*OPC?'),'RadarLab:ScopeIncomplete','采集完成确认失败。');
            waveform.scopeErrors(obj.query(':SYSTem:ERRor?'));
            obj.checkGeneration(generation);
            obj.Complete=true;
        end
    end

    function out=readFresh(obj,folder)
        obj.requireConnected();
        assert(obj.Complete && obj.Armed,'RadarLab:NoFreshData', ...
            '没有本次新采集完成证据，禁止读取旧记录。');
        if nargin<2,paths=radarlab.Paths.get(obj.Root);folder=fullfile(paths.data_dir,['raw_' obj.CaptureId]);end
        guard=obj.beginOperation(); %#ok<NASGU>
        folder=obj.prepareFolder(folder);
        consume=onCleanup(@()obj.clearAcquisition()); %#ok<NASGU>
        generation=obj.Generation;
        id=obj.CaptureId;
        cfg=obj.transportConfig();
        cfg.scope.output_file=fullfile(folder,'raw_scope.mat');
        saved=waveform.scope(cfg,'capture');
        saved.evidence_kind='measured';
        saved.capture_id=id;
        saved.completion_verified=true;
        saved.bandwidth=obj.readBandwidth(saved);
        saved.analog_bandwidth_hz=saved.bandwidth.effective_hz;
        saved.bandwidth_verified=saved.bandwidth.verified;
        saved.clipping_check='not verified by driver';
        if obj.Cfg.scope.clip_query
            clip=zeros(1,obj.Cfg.scope.channel_count);
            for ch=1:obj.Cfg.scope.channel_count
                clip(ch)=str2double(obj.query(sprintf(':CHANnel%d:ADC:CLIPped?',ch)));
            end
            assert(all(isfinite(clip) & ismember(clip,0:3)), ...
                'RadarLab:ClippingQuery','ADC 削顶状态回读无效。');
            waveform.scopeErrors(obj.query(':SYSTem:ERRor?'));
            saved.adc_clipped_status=clip;
            saved.clipped=clip(obj.Cfg.scope.signal_channel)~=0;
            saved.clipping_check='Configured ADC flags cleared before SINGLE and read after fresh acquisition';
        elseif strcmpi(obj.Cfg.scope.profile,'DSOZ592A')
            saved=obj.recordEvidence(saved);
        end
        saved.completion_marker='fresh AER=1 then ADER=1 and OPC=1';
        obj.checkGeneration(generation);
        obj.saveRaw(cfg.scope.output_file,saved);
        obj.checkGeneration(generation);
        out=obj.captureRecord(saved,id,cfg.scope.output_file,'REAL_SCOPE');
        out.completion_verified=true;
        obj.Armed=false;
        obj.Complete=false;
    end

    function out=readCurrent(obj,folder,id,channels)
        obj.requireConnected();
        id=obj.captureIdentifier(id);
        validateattributes(channels,{'numeric'}, ...
            {'real','vector','nonempty','finite','integer','>=',1,'<=',8});
        signal=obj.Cfg.scope.signal_channel;
        assert(channels(1)==signal && numel(unique(channels))==numel(channels), ...
            'RadarLab:ScopeChannel','当前记录下载必须以主信号 CH%d 开始，且通道不得重复。',signal);
        assert(all(channels<=obj.Cfg.scope.channel_count),'RadarLab:ScopeChannel', ...
            '所选示波器仅配置了 CH1–CH%d。',obj.Cfg.scope.channel_count);
        guard=obj.beginOperation(); %#ok<NASGU>
        folder=obj.prepareFolder(folder);
        generation=obj.Generation;
        obj.Cancelled=false;
        obj.Armed=false;
        obj.Complete=false;
        obj.CaptureId=id;
        cfg=obj.transportConfig();
        cfg.scope.channels=channels;
        cfg.scope.optional_channels=setdiff(channels,signal,'stable');
        cfg.scope.output_file=fullfile(folder,'raw_scope.mat');
        saved=waveform.scope(cfg,'capture');
        saved.evidence_kind='measured';
        saved.capture_id=id;
        saved.completion_verified=false;
        saved.download_verified=true;
        saved.acquisition_origin='existing_scope_record';
        saved.completion_marker='Current instrument record downloaded; no SINGLE or fresh-trigger claim';
        saved.bandwidth=obj.readBandwidth(saved);
        saved.analog_bandwidth_hz=saved.bandwidth.effective_hz;
        saved.bandwidth_verified=saved.bandwidth.verified;
        if strcmpi(obj.Cfg.scope.profile,'DSOZ592A'),saved=obj.recordEvidence(saved);end
        obj.checkGeneration(generation);
        obj.saveRaw(cfg.scope.output_file,saved);
        obj.checkGeneration(generation);
        out=obj.captureRecord(saved,id,cfg.scope.output_file,'REAL_SCOPE_CURRENT');
        out.completion_verified=false;
        out.download_verified=true;
        out.acquisition_origin='existing_scope_record';
        out.unavailable_channels=saved.unavailable_channels;
    end

    function cancel(obj)
        % Cancellation is allowed while Busy. Never inject STOP into a reply.
        obj.Generation=obj.Generation+1;
        obj.Armed=false;
        obj.Complete=false;
        obj.Cancelled=true;
        if obj.InFlight
            obj.retire();
        elseif obj.Connected
            obj.write(':STOP');
        end
    end
end
methods (Access=private)
    function guard=beginOperation(obj)
        assert(~obj.Busy,'RadarLab:ScopeBusy','示波器已有正在执行的操作。');
        obj.Busy=true;
        guard=onCleanup(@()obj.finishOperation());
    end
    function finishOperation(obj),obj.Busy=false;end
    function finishExchange(obj),obj.InFlight=false;end
    function clearAcquisition(obj)
        obj.Armed=false;
        obj.Complete=false;
    end
    function requireConnected(obj)
        assert(obj.Connected && ~isempty(obj.Client),'RadarLab:ScopeDisconnected','示波器未连接。');
    end
    function retire(obj)
        obj.Generation=obj.Generation+1;
        obj.Client=[];
        obj.Connected=false;
        obj.Identity='';
        obj.CaptureId='';
        obj.Armed=false;
        obj.Complete=false;
        obj.LastSettings=struct;
    end
    function checkGeneration(obj,generation)
        assert(obj.Generation==generation,'RadarLab:Cancelled', ...
            '示波器操作已取消或连接已变更；丢弃原操作结果。');
        assert(~isempty(obj.Client),'RadarLab:ScopeDisconnected','示波器连接已释放。');
    end
    function cfg=transportConfig(obj)
        cfg=obj.Cfg;
        cfg.scope.transport=struct('query',@(s)obj.query(s), ...
            'write',@(s)obj.write(s),'queryBinary',@(s)obj.binary(s), ...
            'isOpen',@()~isempty(obj.Client));
    end
    function write(obj,command)
        command=obj.commandText(command);
        assert(~obj.InFlight,'RadarLab:ScopeBusy','示波器仍有未完成的响应。');
        generation=obj.Generation;
        try
            writeline(obj.Client,command);
            obj.checkGeneration(generation);
        catch failure
            obj.retire();
            rethrow(failure);
        end
    end
    function answer=query(obj,command)
        command=obj.commandText(command);
        assert(~obj.InFlight,'RadarLab:ScopeBusy','示波器仍有未完成的响应。');
        obj.InFlight=true;
        exchange=onCleanup(@()obj.finishExchange()); %#ok<NASGU>
        generation=obj.Generation;
        try
            client=obj.Client;
            writeline(client,command);
            obj.checkGeneration(generation);
            answer=strtrim(char(readline(client)));
            obj.checkGeneration(generation);
        catch failure
            obj.retire();
            rethrow(failure);
        end
    end
    function yes=bit(obj,command)
        value=str2double(obj.query(command));
        assert(isreal(value) && isscalar(value) && isfinite(value) && ismember(value,[0 1]), ...
            'RadarLab:ScopeReply','示波器事件响应无效。');
        yes=value==1;
    end
    function bytes=binary(obj,command)
        command=obj.commandText(command);
        assert(~obj.InFlight,'RadarLab:ScopeBusy','示波器仍有未完成的响应。');
        obj.InFlight=true;
        exchange=onCleanup(@()obj.finishExchange()); %#ok<NASGU>
        generation=obj.Generation;
        try
            writeline(obj.Client,command);
            obj.checkGeneration(generation);
            began=tic;
            bytes=waveform.readIeeeBlock(@(n)obj.exact(n,began,generation),obj.Cfg.scope.max_block_bytes);
            obj.checkGeneration(generation);
        catch failure
            obj.retire();
            rethrow(failure);
        end
    end
    function bytes=exact(obj,n,began,generation)
        bytes=zeros(n,1,'uint8');
        offset=1;
        while offset<=n
            obj.checkGeneration(generation);
            assert(toc(began)<obj.Cfg.scope.timeout_s,'RadarLab:ScopeTimeout', ...
                '示波器数据传输超时，未接受不完整数据。');
            available=double(obj.Client.NumBytesAvailable);
            assert(isreal(available) && isscalar(available) && isfinite(available) && ...
                available>=0 && available==fix(available), ...
                'RadarLab:ScopeReply','示波器可读字节数无效。');
            count=min(n-offset+1,available);
            if count==0
                drawnow limitrate;
                obj.checkGeneration(generation);
                pause(.002);
                continue;
            end
            data=read(obj.Client,count,'uint8');
            obj.checkGeneration(generation);
            assert(isa(data,'uint8') && isvector(data) && numel(data)==count, ...
                'RadarLab:ScopeReply','示波器返回的原始数据长度无效。');
            bytes(offset:offset+count-1)=data(:);
            offset=offset+count;
            % Yield between chunks so a STOP callback can cancel long reads.
            drawnow limitrate;
        end
    end
    function saved=recordEvidence(obj,saved)
        if isfield(saved.bandwidth,'passband_hz')
            saved.analog_passband_hz=saved.bandwidth.passband_hz;
        end
        for k=1:numel(saved.channels)
            evidence=waveform.scopeRecordEvidence(saved.channels{k});
            saved.channels{k}.record_evidence=evidence;
            if saved.channels{k}.channel==obj.Cfg.scope.signal_channel
                saved.clipping_check='Downloaded format has no verified clipping-code mapping';
                if evidence.clipping_known
                    saved.raw_word_clipped_status=evidence.clipped_status;
                    saved.clipped=evidence.clipped_status~=0;
                    saved.clipping_check='Legacy Infiniium RAW WORD clipping markers in downloaded samples; not acquisition-wide ADC latch';
                end
            end
        end
    end
    function info=readBandwidth(obj,capture)
        signal=obj.Cfg.scope.signal_channel;
        if nargin>1 && strcmpi(obj.Cfg.scope.profile,'DSOZ592A')
            evidence=waveform.scopeRecordEvidence(capture.channels{1});
            if evidence.bandwidth_verified
                info=struct('effective_hz',evidence.passband_hz(2), ...
                    'passband_hz',evidence.passband_hz,'verified',true, ...
                    'signal_channel',signal,'source', ...
                    'Instrument passband estimate from frozen signal-channel preamble; not external calibration');
                return
            end
        end
        if obj.Cfg.scope.bandwidth_query
            prefix=sprintf(':CHANnel%d:ISIM:',signal);
            info=struct('options',obj.query('*OPT?'), ...
                'acquisition_hz',str2double(obj.query(':ACQuire:BANDwidth?')), ...
                'frame_hz',str2double(obj.query(':ACQuire:BANDwidth:FRAMe?')), ...
                'signal_channel',signal, ...
                'signal_limit_enabled',obj.bit([prefix 'BWLimit?']), ...
                'signal_filter_hz',str2double(obj.query([prefix 'BANDwidth?'])), ...
                'filter_type',obj.query([prefix 'BWLimit:TYPE?']));
            values=[info.acquisition_hz info.frame_hz];
            assert(isreal(values) && all(isfinite(values)) && all(values>0), ...
                'RadarLab:Bandwidth','实际带宽查询无效。');
            info.effective_hz=min(values);
            info.verified=true;
            if info.signal_limit_enabled
                assert(isreal(info.signal_filter_hz) && isfinite(info.signal_filter_hz) && ...
                    info.signal_filter_hz>0,'RadarLab:Bandwidth','已启用的通道滤波带宽无效。');
                info.verified=ismember(upper(string(info.filter_type)), ...
                    ["WALL","GAUSSIAN","GAUS","BUTTERWORTH","BUTT"]);
                if info.verified,info.effective_hz=min(info.effective_hz,info.signal_filter_hz);end
            end
            if signal==1
                info.ch1_limit_enabled=info.signal_limit_enabled;
                info.ch1_filter_hz=info.signal_filter_hz;
            end
            info.source=sprintf('Instrument ACQUIRE bandwidth/frame and CH%d active filter readback; not an external calibration',signal);
            waveform.scopeErrors(obj.query(':SYSTem:ERRor?'));
        else
            info=struct('effective_hz',obj.Cfg.scope.nominal_bandwidth_hz, ...
                'verified',false,'signal_channel',signal, ...
                'source','Configured model nominal bandwidth; active bandwidth not queried');
            if strcmpi(obj.Cfg.scope.profile,'DSOZ592A')
                % Channel 2 being enabled selects the reduced-bandwidth path.
                % This is a model ceiling, not a measured bandwidth claim.
                ch2=obj.bit(':CHANnel2:DISPlay?');
                if ch2,info.effective_hz=min(info.effective_hz,33e9);end
                info.channel2_display=ch2;
                info.source='DSOZ592A configured ceiling (59 GHz CH1 only, 33 GHz with CH2 enabled); active filter bandwidth unverified';
                waveform.scopeErrors(obj.query(':SYSTem:ERRor?'));
            end
        end
    end
    function cfg=validateConfig(~,cfg)
        if isfield(cfg,'scope') && isstruct(cfg.scope) && isscalar(cfg.scope)
            if ~isfield(cfg.scope,'port'),cfg.scope.port=5025;end
            if ~isfield(cfg.scope,'timeout_s'),cfg.scope.timeout_s=10;end
            if ~isfield(cfg.scope,'max_block_bytes'),cfg.scope.max_block_bytes=256*1024*1024;end
        end
        assert(isfield(cfg,'scope') && isstruct(cfg.scope) && isscalar(cfg.scope) && ...
            all(isfield(cfg.scope,{'host','port','timeout_s','profile'})), ...
            'RadarLab:ScopeSettings','缺少示波器地址或超时设置。');
        p=cfg.scope;
        radarlab.ScopeAdapter.textValue(p.host,'示波器地址');
        assert(isempty(regexp(char(p.host),'[\s\x00]','once')), ...
            'RadarLab:ScopeSettings','示波器地址包含空白或控制字符。');
        validateattributes(p.port,{'numeric'},{'real','scalar','finite','integer','>=',1,'<=',65535});
        validateattributes(p.timeout_s,{'numeric'},{'real','scalar','finite','positive'});
        try
            profile=waveform.scopeProfile(p);
        catch failure
            error('RadarLab:ScopeSettings','示波器型号或驱动配置无效：%s',failure.message);
        end
        names=setdiff(fieldnames(profile),{'model'});
        for k=1:numel(names),cfg.scope.(names{k})=profile.(names{k});end
        cfg.scope.profile=profile.model;
        if ~isfield(cfg.scope,'channels'),cfg.scope.channels=profile.signal_channel;end
        if isfield(p,'max_block_bytes')
            validateattributes(p.max_block_bytes,{'numeric'}, ...
                {'real','scalar','finite','integer','positive','<=',2^31-1});
        end
    end
    function folder=prepareFolder(obj,folder)
        folder=obj.textValue(folder,'保存目录');
        if ~isfolder(folder)
            [ok,message]=mkdir(folder);
            assert(ok,'RadarLab:CaptureFolder','无法创建采集目录：%s',message);
        end
        assert(~isfile(fullfile(folder,'raw_scope.mat')),'Waveform:CaptureOutput', ...
            'Refuse to overwrite existing acquisition.');
    end
    function out=captureRecord(obj,saved,id,file,source)
        signal=obj.Cfg.scope.signal_channel;
        assert(~isempty(saved.channels) && saved.channels{1}.channel==signal, ...
            'RadarLab:ScopeChannel','首个波形必须为主信号 CH%d。',signal);
        first=saved.channels{1};
        out=struct('time_s',first.time_s,'voltage_v',first.voltage_v, ...
            'sample_rate_hz',1/first.axis_interval_s,'source',source, ...
            'capture_id',id,'raw_samples',first.raw_codes,'preamble',first.preamble, ...
            'metadata',saved,'raw_file',file,'scope_identity',obj.Identity, ...
            'nominal_bandwidth_hz',saved.nominal_bandwidth_hz,'signal_channel',signal);
    end
end
methods (Static, Access=private)
    function value=captureIdentifier(value)
        value=radarlab.ScopeAdapter.textValue(value,'采集编号');
        assert(~any(ismember(value,'/\:*?"<>|')) && ~any(strcmp(value,{'.','..'})), ...
            'RadarLab:CaptureId','采集编号不能包含路径或文件名保留字符。');
    end
    function value=serial(p)
        value='';
        if isfield(p,'expected_serial'),value=char(p.expected_serial);end
    end
    function value=textValue(value,label)
        if isstring(value) && isscalar(value) && ~ismissing(value),value=char(value);end
        assert(ischar(value) && isrow(value) && ~isempty(value) && ...
            ~any(ismember(value,[char(0) char(10) char(13)])), ...
            'RadarLab:ScopeSettings','%s必须为单个非空文本值。',label);
    end
    function value=commandText(value)
        value=radarlab.ScopeAdapter.textValue(value,'SCPI 命令');
    end
    function saveRaw(path,capture)
        % The decoder has already saved original bytes. Add evidence through
        % a same-directory replacement, preserving that file if SAVE fails.
        radarlab.AtomicFile.writeMat(path,struct('capture',capture));
    end
end
end
