function evidence=scopeRecordEvidence(channel)
%SCOPERECORDEVIDENCE Decode legacy Infiniium metadata for a frozen record.
% Z-Series programmer guide 9018-07141, pp. 1620 and 1626-1630:
% https://www.keysight.com/pa/en/assets/9018-07141/programming-guides/9018-07141.pdf
% Passband is the instrument's estimate, not external calibration. WORD code
% markers describe the downloaded record, not the UXR acquisition ADC latch.
evidence=struct('bandwidth_verified',false,'passband_hz',[], ...
    'clipping_known',false,'clipped_status',[]);
assert(isstruct(channel) && isscalar(channel) && ...
    all(isfield(channel,{'preamble','raw_codes'})), ...
    'Waveform:ScopeEvidence','A decoded channel record is required.');
fields=strsplit(strtrim(char(channel.preamble)),',');
if numel(fields)<24,return;end
passband=[str2double(fields{24}),str2double(fields{23})];
if all(isfinite(passband)) && passband(1)>=0 && passband(2)>passband(1)
    evidence.passband_hz=passband;evidence.bandwidth_verified=true;
end
if str2double(fields{1})~=2 || str2double(fields{2})~=1 || ...
        ~isa(channel.raw_codes,'int16') || isempty(channel.raw_codes)
    return
end
low=false;high=false;raw=channel.raw_codes;
for first=1:1048576:numel(raw)
    block=raw(first:min(numel(raw),first+1048575));
    low=low || any(block(:)==int16(-32736));
    high=high || any(block(:)==int16(30720));
end
evidence.clipping_known=true;
evidence.clipped_status=double(low)+2*double(high);
end
