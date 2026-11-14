function mapping = validateMapping(mapping)
%VALIDATEMAPPING Check explicit selected DAC image -> final RF/phase mapping.
% This validates declarations, not the physical wiring or calibration.
arguments
    mapping (1,1) struct
end
required={'schema','sample_rate_hz','word_rate_hz','reference_plane','link_id','ch'};
if ~all(isfield(mapping,required)) || ~strcmp(mapping.schema,'LFM-FINAL-MAP-1') || ...
        ~isequal(mapping.sample_rate_hz,6.4e9) || ~isequal(mapping.word_rate_hz,400e6) || numel(mapping.ch)~=2
    error('LFMQuality:Mapping','Explicit 6.4 GSPS / 16-lane mapping required.');
end
checkText(mapping.reference_plane);checkText(mapping.link_id);
for c=1:2
    ch=mapping.ch(c);
    fields={'logical_channel','physical_port','nyquist_zone','rf_offset_hz', ...
        'frequency_sign','phase_sign','phase_offset_rad'};
    if ~all(isfield(ch,fields)), error('LFMQuality:Mapping','Incomplete channel mapping.'); end
    for n=fields([1 3:7])
        v=ch.(n{1});
        if ~isnumeric(v) || ~isreal(v) || ~isscalar(v) || ~isfinite(v)
            error('LFMQuality:Mapping','Mapping numbers must be finite real scalars.');
        end
    end
    if ch.logical_channel~=c-1 || ~ismember(ch.nyquist_zone,[1 2]) || ...
            ~ismember(ch.frequency_sign,[-1 1]) || ch.phase_sign~=ch.frequency_sign || ch.rf_offset_hz<0
        error('LFMQuality:Mapping','Channel order, Nyquist or coherent frequency/phase sign is invalid.');
    end
    checkText(ch.physical_port);
end
end

function checkText(value)
if ~(ischar(value) && isrow(value) && ~isempty(strtrim(value))) || ...
        ~isempty(regexpi(value,'(^|[^a-z])(pending|tbd|replace|unknown)([^a-z]|$)','once'))
    error('LFMQuality:Mapping','Supply an identified reference plane, link and physical port.');
end
end
