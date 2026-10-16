function mapping=validatePhaseReference(mapping)
%VALIDATEPHASEREFERENCE Schema3 LO phase is declared at actual DAC frame t=0.
% origin_s belongs only to the RF trajectory; no external LO epoch is bound.
if ~isstruct(mapping) || ~isscalar(mapping)
    error('LFMQuality:PhaseReference','Mapping must be a scalar struct.');
end
if ~isfield(mapping,'phase_reference'),mapping.phase_reference='dac_frame';end
value=mapping.phase_reference;
if ~(ischar(value) && isrow(value) || isstring(value) && isscalar(value)) || ...
        ~strcmp(value,'dac_frame')
    error('LFMQuality:PhaseReference','mapping.phase_reference must be dac_frame; engine/trigger epochs are unsupported.');
end
mapping.phase_reference='dac_frame';
end
