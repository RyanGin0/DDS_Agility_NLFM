function [model, fit] = identifyLink(capture, metadata, profile)
%IDENTIFYLINK Complex least-squares response from coherent repeated phasors.
% capture.freq_hz is F-by-1; reference/response are F-by-R complex volts,
% R>=2. Both arrays must share clock/phase/reference plane; no implicit
% alignment, conjugation, dB conversion, RF acquisition or extrapolation.
% Run scripts/link_correction/run_offline_tests.ps1 -Suite identification.
fields={'freq_hz','reference','response','capture_id','evidence_kind'};
if ~isstruct(capture) || ~isscalar(capture) || ~all(isfield(capture,fields))
    error('WP8B:IdentificationInput','Explicit coherent capture required.');
end
f=capture.freq_hz;x=capture.reference;y=capture.response;
if ~isfloat(f) || ~isreal(f) || ~isvector(f) || numel(f)<2 || ...
        any(~isfinite(f(:))) || any(diff(f(:))<=0) || ...
        ~isfloat(x) || ~isfloat(y) || ~ismatrix(x) || ~isequal(size(x),size(y)) || ...
        size(x,1)~=numel(f) || size(x,2)<2 || any(~isfinite(x(:))) || any(~isfinite(y(:)))
    error('WP8B:IdentificationInput','Ordered frequencies and matching F-by-R phasors, R>=2, required.');
end
if ~ischar(capture.capture_id) || ~isrow(capture.capture_id) || isempty(strtrim(capture.capture_id)) || ...
        ~ischar(capture.evidence_kind) || ~any(strcmp(capture.evidence_kind,{'synthetic','measured'})) || ...
        ~isstruct(metadata) || ~isscalar(metadata) || ~isfield(metadata,'calibration_id') || ...
        ~ischar(metadata.calibration_id) || ~isrow(metadata.calibration_id) || isempty(strtrim(metadata.calibration_id))
    error('WP8B:IdentificationInput','Explicit capture and calibration provenance required.');
end
if strcmp(capture.evidence_kind,'synthetic') && ~contains(lower(metadata.calibration_id),'synthetic')
    error('WP8B:IdentificationInput','Synthetic capture must retain synthetic calibration identity.');
end
names={'min_reference_power_v2','min_coherence','max_normalized_residual'};
if ~isstruct(profile) || ~isscalar(profile) || ~all(isfield(profile,names))
    error('WP8B:IdentificationProfile','Explicit excitation/fit thresholds required.');
end
for index=1:numel(names)
    value=profile.(names{index});
    if ~isnumeric(value) || ~isreal(value) || ~isscalar(value) || ~isfinite(value)
        error('WP8B:IdentificationProfile','Thresholds must be finite real scalars.');
    end
end
if profile.min_reference_power_v2<=0 || profile.min_coherence<0 || profile.min_coherence>1 || ...
        profile.max_normalized_residual<0 || profile.max_normalized_residual>1
    error('WP8B:IdentificationProfile','Power must be positive; fit limits in [0,1].');
end
x=double(x);y=double(y);
px=mean(abs(x).^2,2);py=mean(abs(y).^2,2);cross=mean(conj(x).*y,2);
if any(~isfinite(px)) || any(~isfinite(py)) || any(~isfinite(cross)) || ...
        any(px<profile.min_reference_power_v2) || any(py<=0)
    error('WP8B:IdentificationExcitation','Insufficient or numerically invalid excitation/response power.');
end
response=cross./px;
% Calculate normalized correlations before squaring to avoid px*py overflow.
coherence=min(1,max(0,abs((cross./sqrt(px))./sqrt(py)).^2));
residual=sqrt(mean(abs(y-response.*x).^2,2)./py);
if any(~isfinite(residual)) || any(coherence<profile.min_coherence) || ...
        any(residual>profile.max_normalized_residual)
    error('WP8B:IdentificationQuality','Coherence/residual quality gate failed; no model published.');
end
fit.schema='WP8B-IDENTIFICATION-1';
fit.algorithm='complex-least-squares-sum(conj(x)*y)/sum(abs(x)^2)';
fit.capture_id=capture.capture_id;
fit.evidence_kind=capture.evidence_kind;
fit.repeats=size(x,2);
fit.reference_power_v2=px;
fit.response_power_v2=py;
fit.coherence=coherence;
fit.normalized_residual=residual;
fit.profile=profile;
fit.input_sha256=captureDigest(capture,metadata,profile);
fit.hardware_or_rf_acceptance=false;
metadata.identification=fit;
% Existing linkModel owns bandwidth, null rejection and channel mapping.
model=link_correction.linkModel(f,response,metadata);
end

function hash=captureDigest(capture,metadata,profile)
digest=java.security.MessageDigest.getInstance('SHA-256');
append(digest,uint8('WP8B-IDENTIFICATION-1'));
values={capture.freq_hz,real(capture.reference),imag(capture.reference), ...
    real(capture.response),imag(capture.response)};
names={'freq_hz','reference_real','reference_imag','response_real','response_imag'};
[~,~,endian]=computer;
for index=1:numel(values)
    value=double(values{index});
    if index==1,value=value(:);end
    dimensions=uint64(size(value));value=value(:);
    if endian=='B',dimensions=swapbytes(dimensions);value=swapbytes(value);end
    append(digest,[uint8(names{index}) uint8(0)]);
    append(digest,typecast(dimensions,'uint8'));
    append(digest,typecast(value,'uint8'));
end
provenance=struct('capture_id',capture.capture_id,'evidence_kind',capture.evidence_kind, ...
    'metadata',orderfields(metadata),'profile',orderfields(profile));
append(digest,unicode2native(jsonencode(orderfields(provenance)),'UTF-8'));
hash=upper(reshape(dec2hex(typecast(digest.digest(),'uint8'),2).',1,[]));
end
function append(digest,bytes)
buffer=javaMethod('wrap','java.nio.ByteBuffer',typecast(uint8(bytes(:)).','int8'));
javaMethod('update',digest,buffer);
end
