function model = bindModel(model, mapping, logicalChannel)
%BINDMODEL Bind a supplied H to an explicitly checked final-plane mapping.
% Does not authenticate measured labels; retain raw calibration evidence.
arguments
    model (1,1) struct
    mapping (1,1) struct
    logicalChannel (1,1) double {mustBeMember(logicalChannel,[0 1])}
end
mapping=lfm_correction.validateMapping(mapping);
model=link_correction.linkModel(model.freq_hz,model.response,model.metadata);
meta=model.metadata;ch=mapping.ch(logicalChannel+1);
if meta.logical_channel~=logicalChannel || ~strcmp(meta.physical_port,ch.physical_port) || ...
        ~strcmp(meta.reference_plane,mapping.reference_plane)
    error('LFMQuality:ModelBinding','H channel, port and final reference plane must match.');
end
if ~isempty(regexpi(meta.calibration_id,'(^|[^a-z])(pending|tbd|replace|unknown)([^a-z]|$)','once'))
    error('LFMQuality:ModelBinding','Calibration identity is unresolved.');
end
model.metadata.quality_binding=struct('link_id',mapping.link_id, ...
    'sample_rate_hz',mapping.sample_rate_hz,'word_rate_hz',mapping.word_rate_hz, ...
    'reference_plane',mapping.reference_plane,'channel',ch);
end
