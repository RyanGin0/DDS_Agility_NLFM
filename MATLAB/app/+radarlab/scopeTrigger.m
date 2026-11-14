function [source,channel]=scopeTrigger(config)
%SCOPETRIGGER Resolve AUX without treating it as a downloadable waveform.
kind='CHANNEL';
if isfield(config,'scope_trigger_source'),kind=char(config.scope_trigger_source);end
assert(ismember(upper(string(kind)),["CHANNEL","AUX"]), ...
    'RadarLab:Trigger','触发源须为 CHANNEL 或 AUX。');
channel=[];
if strcmpi(kind,'AUX')
    source='AUX';
else
    channel=config.scope_trigger_channel;
    validateattributes(channel,{'numeric'}, ...
        {'real','scalar','finite','integer','>=',1,'<=',config.scope_channel_count});
    source=sprintf('CHANnel%d',channel);
end
end
