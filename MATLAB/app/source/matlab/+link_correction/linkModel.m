function model = linkModel(freqHz, response, metadata)
%LINKMODEL Validate supplied complex voltage response; no RF measurement.
% Frequency in Hz is strictly increasing. The calibrated band must lie on
% the supplied frequency axis; evaluateLink applies the model at query points.
if ~isfloat(freqHz) || ~isreal(freqHz) || ~isvector(freqHz) || numel(freqHz)<2 || ...
        any(~isfinite(freqHz(:))) || any(diff(freqHz(:))<=0) || ...
        ~isfloat(response) || ~isvector(response) || numel(response)~=numel(freqHz) || ...
        any(~isfinite(response(:))) || ~isstruct(metadata) || ~isscalar(metadata)
    error('WP8B:Model','Invalid frequency axis, response, or metadata.');
end
required={'logical_channel','physical_port','reference_plane','frequency_mapping', ...
    'calibration_id','valid_band_hz','min_magnitude'};
if ~all(isfield(metadata,required))
    error('WP8B:Model','Missing model provenance or validity fields.');
end
for name={'physical_port','reference_plane','frequency_mapping','calibration_id'}
    value=metadata.(name{1});
    if ~(ischar(value) && isrow(value) && ~isempty(strtrim(value)))
        error('WP8B:Model','Model provenance must be nonempty character rows.');
    end
end
band=metadata.valid_band_hz;
minimum=metadata.min_magnitude;
if ~isnumeric(metadata.logical_channel) || ~isscalar(metadata.logical_channel) || ...
        ~ismember(metadata.logical_channel,[0 1]) || ...
        ~isnumeric(band) || ~isreal(band) || numel(band)~=2 || any(~isfinite(band)) || ...
        band(1)>=band(2) || band(1)<freqHz(1) || band(2)>freqHz(end) || ...
        ~isnumeric(minimum) || ~isreal(minimum) || ~isscalar(minimum) || ...
        ~isfinite(minimum) || minimum<=0 || any(abs(response(:))<minimum)
    error('WP8B:Model','Invalid channel, band, or zero/near-zero response.');
end
model.schema='WP8B-LINK-1';
model.freq_hz=double(freqHz(:));
model.response=double(response(:));
model.metadata=metadata;
end
