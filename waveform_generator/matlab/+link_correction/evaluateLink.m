function response = evaluateLink(model, freqHz)
%EVALUATELINK Log-magnitude/unwrapped-phase interpolation; never extrapolate.
if ~isstruct(model) || ~all(isfield(model,{'freq_hz','response','metadata'}))
    error('WP8B:Model','Not a link model.');
end
model=link_correction.linkModel(model.freq_hz,model.response,model.metadata);
band=model.metadata.valid_band_hz;
if ~isfloat(freqHz) || ~isreal(freqHz) || isempty(freqHz) || ...
        any(~isfinite(freqHz(:))) || any(freqHz(:)<band(1) | freqHz(:)>band(2))
    error('WP8B:Band','Query must be finite and inside the calibrated band.');
end
logAmplitude=interp1(model.freq_hz,log(abs(model.response)),double(freqHz),'linear');
phase=interp1(model.freq_hz,unwrap(angle(model.response)),double(freqHz),'linear');
response=exp(logAmplitude+1i*phase);
end
