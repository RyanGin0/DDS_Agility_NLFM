function [frequencyHz, phaseRad] = reference(timeSeconds, target)
%REFERENCE One commanded global ramp and integrated phase; no fitted pieces.
arguments
    timeSeconds (:,1) double {mustBeReal,mustBeFinite}
    target (1,1) struct
end
fields={'start_hz','stop_hz','duration_s','origin_s','phase0_rad','reference_plane'};
if ~all(isfield(target,fields)),error('LFMQuality:Target','Complete global target required.');end
for name=fields(1:5)
    v=target.(name{1});
    if ~isnumeric(v) || ~isreal(v) || ~isscalar(v) || ~isfinite(v)
        error('LFMQuality:Target','Target numbers must be finite real scalars.');
    end
end
if target.duration_s<=0 || min([target.start_hz target.stop_hz])<0 || ...
        ~(ischar(target.reference_plane) && isrow(target.reference_plane) && ~isempty(strtrim(target.reference_plane)))
    error('LFMQuality:Target','Invalid global target.');
end
local=timeSeconds-target.origin_s;
slope=(target.stop_hz-target.start_hz)/target.duration_s;
frequencyHz=target.start_hz+slope*local;
phaseRad=target.phase0_rad+2*pi*(target.start_hz*local+0.5*slope*local.^2);
end
