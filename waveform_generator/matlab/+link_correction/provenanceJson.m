function text = provenanceJson(compiled)
%PROVENANCEJSON Losslessly label ideal infinite residual SFDR for JSON.
% Canonical image manifest/CRC remain owned by correction_image; this is a sidecar only.
if ~isstruct(compiled) || ~isfield(compiled,'schema') || ~strcmp(compiled.schema,'WP8B-COMPILED-1')
    error('WP8B:Manifest','Expected a compiled channel.');
end
if isinf(compiled.metrics.residual_sfdr_db) && compiled.metrics.residual_sfdr_db>0
    compiled.metrics.residual_sfdr_db='positive_infinity';
end
text=jsonencode(compiled);
end
