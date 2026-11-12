function [s,cfg]=settings(c,root)
%SETTINGS Current instrument values -> driver settings, without device access.
% Waveform drafts do not enter the connection/STOP path. The signal channel
% uses the quick-panel values; all other channels use scope_channel_settings.
paths=radarlab.Paths.get(root);addpath(paths.matlab_source_dir);
c=radarlab.upgradeConfig(c);
s=waveform_config('defaults','lfm');
names=fieldnames(c);
for k=1:numel(names)
    name=names{k};
    if startsWith(name,'scope_') || startsWith(name,'fpga_')
        s.(name)=c.(name);
    end
end
s.compensation_enabled=false;
s.stitch_enabled=false;
s.scope_expected_serial=c.scope_serial;
cfg=waveform_config(s,root,true);
profile=waveform.scopeProfile(cfg.scope);
signal=profile.signal_channel;
validateattributes(c.scope_trigger_channel,{'numeric'}, ...
    {'real','scalar','finite','integer','>=',1,'<=',profile.channel_count});
assert(ismember(string(c.scope_trigger_slope),["POSitive","NEGative","EITHer"]), ...
    'RadarLab:Trigger','触发边沿必须为正沿、负沿或双沿。');
[triggerSource,triggerChannel]=radarlab.scopeTrigger(c);
channels=[signal triggerChannel];
if c.scope_capture_ch2,channels(end+1)=c.scope_monitor_channel;end
s.scope_channels=unique(channels,'stable');
s.scope_optional_channels=setdiff(s.scope_channels,signal,'stable');
s.scope_acquisition_timeout_s=c.scope_timeout_s;
validateattributes(s.scope_channels,{'numeric'}, ...
    {'real','vector','finite','integer','>=',1,'<=',profile.channel_count});
points='AUTO';
if ~c.scope_auto_points,points=c.scope_points;end
s.scope_settings=struct('timebase_scale_s',c.scope_range_s/10, ...
    'timebase_position_s',c.scope_position_s,'channels',channelSettings(c,profile,s.scope_channels), ...
    'trigger',struct('source',triggerSource, ...
    'slope',c.scope_trigger_slope,'level_v',c.scope_level_v,'sweep',c.scope_trigger_sweep), ...
    'raw_acquisition',true,'sample_rate_hz',c.scope_sample_rate_hz,'acquire_points',points);
cfg.scope.settings=s.scope_settings;
if ~isempty(c.scope_trigger_hysteresis)
    s.scope_settings.trigger.hysteresis=c.scope_trigger_hysteresis;
    cfg.scope.settings=s.scope_settings;
end
cfg.scope.channels=s.scope_channels;
cfg.scope.optional_channels=s.scope_optional_channels;
cfg.scope.signal_channel=signal;
cfg.scope.acquisition_timeout_s=c.scope_timeout_s;
cap=radarlab.capabilities(root);
cfg.fpga.expected_build_id=cap.expected_build_id32;
end

function rows=channelSettings(c,profile,captureChannels)
count=profile.channel_count;
rows=repmat(struct('channel',1,'display',false,'scale_v',.2, ...
    'offset_v',0,'coupling',profile.input_modes{1}),1,count);
for channel=1:count
    rows(channel).channel=channel;
    rows(channel).display=ismember(channel,captureChannels);
end
% Preserve the original auxiliary channel defaults for legacy configurations.
if count>=3
    rows(3).scale_v=1;
    if ismember('DC',profile.input_modes),rows(3).coupling='DC';end
end
extra=c.scope_channel_settings;
assert(isempty(extra) || isstruct(extra),'RadarLab:ScopeSettings', ...
    '其他通道设置必须为结构体数组。');
seen=[];
for k=1:numel(extra)
    row=extra(k);
    assert(all(isfield(row,{'channel','display','scale_v','offset_v','coupling'})), ...
        'RadarLab:ScopeSettings','其他通道缺少显示、量程、偏移或输入模式。');
    validateattributes(row.channel,{'numeric'}, ...
        {'real','scalar','finite','integer','>=',1,'<=',count});
    assert(row.channel~=profile.signal_channel && ~ismember(row.channel,seen), ...
        'RadarLab:ScopeSettings','其他通道不能重复，也不能覆盖主信号通道设置。');
    seen(end+1)=row.channel; %#ok<AGROW>
    rows(row.channel)=struct('channel',row.channel,'display',row.display, ...
        'scale_v',row.scale_v,'offset_v',row.offset_v,'coupling',row.coupling);
end
rows(profile.signal_channel)=struct('channel',profile.signal_channel,'display',true, ...
    'scale_v',c.scope_scale_v,'offset_v',c.scope_offset_v,'coupling',c.scope_impedance);
% A requested capture role takes priority over a previously hidden channel.
for channel=captureChannels,rows(channel).display=true;end
end
