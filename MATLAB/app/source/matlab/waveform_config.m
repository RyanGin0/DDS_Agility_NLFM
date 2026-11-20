function cfg = waveform_config(settings, workspaceRoot, connectionOnly)
%DDS_CONTROL_CONFIG Visible panel values -> existing LAB2 configuration.
% s=waveform_config('defaults','nlfm'); cfg=waveform_config(s,root);
% Configuration only: no device connection.
if ischar(settings) || isstring(settings)
    assert(strcmp(settings,'defaults'),'DDSPanel:Action','Unknown configuration action.');
    cfg=defaults(string(workspaceRoot));return
end
if nargin<3,connectionOnly=false;end
cfg=waveform.example(modeName(settings.experiment));
cfg.compensation=false;cfg.schema=3;cfg.lab=struct('enabled',true);cfg.pri_us=settings.pri_us;
cfg.fpga=struct('host',char(settings.fpga_host),'port',settings.fpga_port,'timeout_s',5);
if isfield(settings,'fpga_timeout_s'),cfg.fpga.timeout_s=settings.fpga_timeout_s;end
if isfield(settings,'fpga_model'),cfg.fpga.model=char(settings.fpga_model);end
if isfield(settings,'fpga_driver'),cfg.fpga.driver=char(settings.fpga_driver);end
paths=radarlab.Paths.get();
cfg.scope=struct('profile',char(settings.scope_model),'host',char(settings.scope_host), ...
    'port',5025,'timeout_s',10,'channels',[1 2],'output_file', ...
    fullfile(paths.data_dir,['scope_' char(datetime('now','Format','yyyyMMdd_HHmmss_SSS')) '.mat']));
cfg.ui=struct('plot',true,'verbose',true);cfg.nlfm.shape='quadratic';
if isfield(settings,'global_nlfm_duration_us')
    cfg.nlfm.global_duration_us=settings.global_nlfm_duration_us;
    if isfield(settings,'global_nlfm_rf_mapping'),cfg.nlfm.rf_mapping=settings.global_nlfm_rf_mapping;end
end
cfg.panel_metadata=struct('model_file',char(settings.quality_file));
if isfield(settings,'scope_settings'),cfg.scope.settings=settings.scope_settings;end
if isfield(settings,'scope_channels'),cfg.scope.channels=settings.scope_channels;end
% Optional profile capabilities are shared by GUI/JSON configurations.
scopeFields={'driver','channel_count','nominal_bandwidth_hz','input_modes', ...
    'clip_query','bandwidth_query','signal_channel','monitor_channel', ...
    'max_block_bytes','port','optional_channels'};
for index=1:numel(scopeFields)
    name=scopeFields{index};source=['scope_' name];
    if isfield(settings,source),cfg.scope.(name)=settings.(source);end
end
if isfield(settings,'scope_expected_serial') && strlength(string(settings.scope_expected_serial))>0
    cfg.scope.expected_serial=char(settings.scope_expected_serial);
end
cfg.scope.acquisition_timeout_s=30;
if isfield(settings,'scope_timeout_s'),cfg.scope.timeout_s=settings.scope_timeout_s;end
if isfield(settings,'scope_acquisition_timeout_s'),cfg.scope.acquisition_timeout_s=settings.scope_acquisition_timeout_s;end
cfg.scope.screenshot_file=fullfile(paths.data_dir, ...
    ['scope_screen_' char(datetime('now','Format','yyyyMMdd_HHmmss_SSS')) '.png']);
if connectionOnly
    % STOP/status must not depend on edited waveform cells or an H file.
elseif strcmp(settings.experiment,'lfm')
    [cfg.ch,cfg.dac.nyquist]=channels(settings.channels);
    referenceOnly=isfield(settings,'quality_reference_enabled') && settings.quality_reference_enabled;
    needsModelMapping=(settings.stitch_enabled || referenceOnly) && strlength(string(settings.quality_file))>0;
    if settings.compensation_enabled || needsModelMapping
        assert(strlength(string(settings.quality_file))>0 && isfile(settings.quality_file), ...
            'DDSPanel:Model','启用预失真前，请选择包含 quality 或 cfg.quality 的实际模型 MAT 文件。');
        data=load(settings.quality_file);
        handle=fopen(settings.quality_file,'rb');assert(handle>=0);close=onCleanup(@()fclose(handle));
        cfg.panel_metadata.model_sha256=lower(sha256_hex_compat(fread(handle,inf,'*uint8')));clear close;
        if isfield(data,'quality'),cfg.quality=data.quality;
        elseif isfield(data,'cfg') && isfield(data.cfg,'quality'),cfg.quality=data.cfg.quality;
        else,error('DDSPanel:Model','MAT 文件须包含 quality 或 cfg.quality。');end
        assert(isstruct(cfg.quality) && isscalar(cfg.quality) && ...
            all(isfield(cfg.quality,{'models','mapping','target','options'})), ...
            'DDSPanel:Model','quality 需要完整的 models、mapping、target 和 options。');
        cfg.compensation=settings.compensation_enabled;
    end
    if settings.stitch_enabled || cfg.compensation || referenceOnly
        assert(all(strcmp({cfg.ch.kind},'LFM')),'DDSPanel:Stitch','共同目标模式的两路类型必须为 LFM。');
        if isfield(cfg,'quality'),mapping=cfg.quality.mapping;
        else
            sample=waveform_controller('preset','stitch');mapping=sample.stitch.mapping;
            for c=1:2,mapping.ch(c).nyquist_zone=cfg.dac.nyquist(c);end
        end
        assert(isequal([mapping.ch.nyquist_zone],cfg.dac.nyquist),'DDSPanel:Nyquist', ...
            '表格 Nyquist 设置必须与模型 mapping 的两路区域一致。');
        active=cfg.ch([cfg.ch.enabled]);assert(~isempty(active),'DDSPanel:Channel','至少启用一个通道');
        first=min([active.delay_us]);last=max([active.delay_us]+[active.width_us]);
        overlap=min([cfg.ch.delay_us]+[cfg.ch.width_us])-max([cfg.ch.delay_us]);
        if settings.stitch_enabled
            assert(cfg.ch(1).delay_us<=cfg.ch(2).delay_us && overlap>0, ...
                'DDSPanel:Stitch','拼接需要 CH0 在前、CH1 在后且窗口重叠；例如起点 0/400 us、长度各 500 us。');
        end
        assert(last>first,'DDSPanel:Duration','共同目标长度必须为正。');
        target=struct('kind','LFM','start_hz',settings.stitch_start_mhz*1e6, ...
            'stop_hz',settings.stitch_stop_mhz*1e6,'duration_s',(last-first)*1e-6, ...
            'origin_s',first*1e-6,'phase0_rad',0,'reference_plane',mapping.reference_plane);
        if cfg.compensation && exist('data','var') && isfield(data,'calibration') && ...
                isfield(data.calibration,'chirp_slope_hz_per_s')
            measuredSlope=data.calibration.chirp_slope_hz_per_s;
            requestedSlope=(target.stop_hz-target.start_hz)/target.duration_s;
            assert(isnumeric(measuredSlope) && isscalar(measuredSlope) && isfinite(measuredSlope), ...
                'DDSPanel:CalibrationMetadata','模型标定斜率元数据无效。');
            cfg.panel_metadata.calibration_slope_hz_per_s=measuredSlope;
            cfg.panel_metadata.requested_slope_hz_per_s=requestedSlope;
            cfg.panel_metadata.cross_slope=abs(requestedSlope-measuredSlope)>max(1,abs(measuredSlope)*1e-9);
            if cfg.panel_metadata.cross_slope
                cfg.panel_metadata.compensation_notice=sprintf('允许跨斜率使用H模型：标定 %.9g，当前 %.9g Hz/s。标定斜率仅作溯源；本次补偿效果尚未实测验证。',measuredSlope,requestedSlope);
            end
        end
        for c=1:2
            if ~cfg.ch(c).enabled,continue,end
            fraction=([cfg.ch(c).delay_us,cfg.ch(c).delay_us+cfg.ch(c).width_us]-first)/(last-first);
            rf=target.start_hz+(target.stop_hz-target.start_hz)*fraction;
            dac=(rf-mapping.ch(c).rf_offset_hz)/mapping.ch(c).frequency_sign/1e6;
            cfg.ch(c).start_MHz=dac(1);cfg.ch(c).stop_MHz=dac(2);
        end
        if settings.stitch_enabled,cfg.stitch=struct('enabled',true,'mapping',mapping,'target',target);end
        if isfield(cfg,'quality'),cfg.quality.target=target;end
    end
else
    [cfg.ch,cfg.dac.nyquist]=channels(settings.channels);
end
% Supported network firmware identity; no local build artifacts required.
cap=radarlab.capabilities(workspaceRoot);
cfg.fpga.expected_build_id=cap.expected_build_id32;
end

function mode=modeName(experiment)
switch string(experiment)
    case "nlfm",mode='NLFM_DEMO';
    case "lfm",mode='LFM_QUALITY';
    otherwise,error('DDSPanel:Mode','选择 nlfm 或 lfm；波形组捷变已移除。');
end
end

function [pair,zones]=channels(rows)
assert(iscell(rows) && size(rows,1)==2 && ismember(size(rows,2),[10 11]), ...
    'DDSPanel:Table','需要两路参数（含可选使能列）。');
for c=1:2
    kind=upper(string(rows{c,1}));
    assert(isscalar(kind) && ismember(kind,["CW","LFM","NLFM"]),'DDSPanel:Kind','类型须为 CW/LFM/NLFM。');
    for k=2:10,validateattributes(rows{c,k},{'numeric'},{'scalar','real','finite'});end
    enabled=true;if size(rows,2)==11,enabled=rows{c,11};end
    assert(islogical(enabled) && isscalar(enabled),'DDSPanel:Enabled','使能须为 logical。');
    pair(c)=struct('kind',char(kind),'shape','quadratic','enabled',enabled,'start_MHz',rows{c,2}, ...
        'stop_MHz',rows{c,3},'width_us',rows{c,4},'delay_us',rows{c,5}, ...
        'amplitude',rows{c,6},'phase_deg',rows{c,7},'advance_ps',rows{c,8}, ...
        'phase_trim_deg',rows{c,9}); %#ok<AGROW>
    zones(c)=rows{c,10}; %#ok<AGROW>
end
end

function s=defaults(experiment)
modeName(experiment);
s=struct('experiment',char(experiment),'pri_us',1000,'stitch_enabled',false,'stitch_start_mhz',100, ...
    'stitch_stop_mhz',900,'compensation_enabled',false,'quality_file','', ...
    'fpga_host','192.168.1.10','fpga_port',5001,'scope_model','UXR0134A','scope_host','192.168.1.3');
s.channels={'NLFM',450,2950,500,0,1,0,0,0,1;'NLFM',450,2950,500,500,1,0,0,0,1};
if experiment=="lfm"
    s.channels={'LFM',450,2950,500,0,1,0,0,0,1;'LFM',450,2950,500,500,1,0,0,0,1};
    s.stitch_enabled=false;
end
s.channels(:,11)={true};
s.scope_channels=[1 2 4];
s.scope_expected_serial='MY59180126';
s.scope_settings=struct('timebase_scale_s',150e-6,'timebase_position_s',600e-6, ...
    'channels',struct('channel',{1,2,3,4},'display',{true,true,false,true}, ...
    'scale_v',{.02,.2,.1,.02},'offset_v',{0,.3,0,0}, ...
    'coupling',{'DC50','DC50','DC50','DC50'}), ...
    'trigger',struct('source','CHANnel2','slope','NEGative','level_v',.4,'sweep','TRIGgered'), ...
    'raw_acquisition',true,'sample_rate_hz',32e9,'acquire_points',48000000);
end
