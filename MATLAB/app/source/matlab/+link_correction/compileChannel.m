function compiled = compileChannel(samples, model, holdCycles, profile, normalization, enforceQuality)
%COMPILECHANNEL Compile explicit sample trajectories, not guessed DDS F/K.
% Outputs uint32 entries and quantized, sample-level offline quality metrics.
% Optional normalization is a shared pair scale; default preserves legacy.
if nargin<6,enforceQuality=true;end
validateattributes(enforceQuality,{'logical'},{'scalar'});
required={'baseline_phase_rad','target_phase_rad','frequency_hz','kind'};
if ~isstruct(samples) || ~isscalar(samples) || ~all(isfield(samples,required)) || ...
        ~ischar(samples.kind) || ~any(strcmp(samples.kind,{'LFM','NLFM','synthetic'}))
    error('WP8B:Samples','Missing/invalid sample trajectory.');
end
for name=required(1:3)
    value=samples.(name{1});
    if ~isfloat(value) || ~isreal(value) || ~isvector(value) || any(~isfinite(value(:)))
        error('WP8B:Samples','Trajectories must be finite real floating-point vectors.');
    end
end
base=double(samples.baseline_phase_rad(:));target=double(samples.target_phase_rad(:));
frequency=double(samples.frequency_hz(:));count=numel(base);words=count/16;
if count<16 || mod(count,16)~=0 || words>200000 || numel(target)~=count || numel(frequency)~=count
    error('WP8B:Samples','Exactly 16 samples per word, matching shapes, 1..200000 words required.');
end
names={'max_amplitude_ripple_db','max_phase_rms_rad','max_frequency_rms_hz','min_residual_sfdr_db'};
if ~isstruct(profile) || ~isscalar(profile) || ~all(isfield(profile,names))
    error('WP8B:Profile','Explicit quality profile required.');
end
for index=1:numel(names)
    value=profile.(names{index});
    if ~isnumeric(value) || ~isreal(value) || ~isscalar(value) || ~isfinite(value) || (index<4 && value<0)
        error('WP8B:Profile','Invalid quality threshold.');
    end
end
% Already have an exact integer word count. Do not round-trip through seconds:
% 3/400e6*400e6 is not necessarily exactly 3 in binary floating point.
if ~isnumeric(holdCycles) || ~isreal(holdCycles) || ~isscalar(holdCycles) || ...
        ~isfinite(holdCycles) || fix(holdCycles)~=holdCycles || holdCycles<1 || holdCycles>words
    error('WP8B:Hold','Canonical finite hold domain is 1..CHANNEL_WORDS.');
end
length=ceil(words/double(holdCycles));
if length>65536
    error('WP8B:Capacity','LUT exceeds 65536 entries; waveform is never truncated.');
end
response=link_correction.evaluateLink(model,frequency);
linkPhase=unwrap(angle(response));
minimumMagnitude=min(abs(response));
override=nargin>=5;
if ~override
    normalization=minimumMagnitude;
elseif ~isnumeric(normalization) || ~isreal(normalization) || ~isscalar(normalization) || ...
        ~isfinite(normalization) || normalization<=0 || normalization>minimumMagnitude
    error('WP8B:Normalization','Explicit shared normalization must be positive and no greater than the minimum response.');
end
inverseAmplitude=normalization./abs(response);
residual=target-base-linkPhase;
first=(0:length-1)'*16*double(holdCycles)+1;
last=min(first+16*double(holdCycles)-1,count);
centers=(first+last)/2;
phase=dac_math.quantizePhase(interp1((1:count)',residual,centers,'linear'));
amp=dac_math.quantizeAmplitude(interp1((1:count)',inverseAmplitude,centers,'linear'));
entries=bitor(bitshift(uint32(amp),16),uint32(phase));
entryIndex=floor((0:count-1)'/(16*double(holdCycles)))+1;
phaseError=base+double(phase(entryIndex))*(2*pi/65536)+linkPhase-target;
wrapped=mod(phaseError+pi,2*pi)-pi;
gain=double(amp(entryIndex))/65536.*abs(response)/normalization;
metrics.amplitude_ripple_db=20*log10(max(gain)/min(gain));
metrics.phase_rms_rad=sqrt(mean(wrapped.^2));
frequencyError=diff(unwrap(wrapped))*(6.4e9/(2*pi));
metrics.frequency_rms_hz=sqrt(mean(frequencyError.^2));
envelope=gain.*exp(1i*wrapped);
spectrum=abs(fft(envelope));
spur=max(spectrum(2:end));
metrics.residual_sfdr_db=20*log10(spectrum(1)/spur);
passes=metrics.amplitude_ripple_db<=profile.max_amplitude_ripple_db && ...
    metrics.phase_rms_rad<=profile.max_phase_rms_rad && ...
    metrics.frequency_rms_hz<=profile.max_frequency_rms_hz && ...
    metrics.residual_sfdr_db>=profile.min_residual_sfdr_db;
% The interactive compensation path disables quality gating explicitly.
% Preserve strict behavior for standalone quality-search/research callers.
if enforceQuality && ~passes
    error('WP8B:Quality','hold=%u rejected: ripple=%g dB phase=%g rad freq=%g Hz residualSFDR=%g dB', ...
        holdCycles,metrics.amplitude_ripple_db,metrics.phase_rms_rad,metrics.frequency_rms_hz,metrics.residual_sfdr_db);
end
compiled.quality_gate_enabled=enforceQuality;compiled.reference_profile_met=passes;
compiled.schema='WP8B-COMPILED-1';compiled.kind=samples.kind;
compiled.channel_words=uint32(words);compiled.lut_hold_cycles=uint32(holdCycles);
compiled.lut_length=uint32(length);compiled.lut_entries=entries;
compiled.normalization=normalization;compiled.metrics=metrics;compiled.profile=profile;
compiled.model_metadata=model.metadata;compiled.quantization='WP5-phase-u16-amp-Q0.16';
compiled.sample_rate_hz=6.4e9;compiled.samples_per_word=uint32(16);
compiled.evidence_kind='offline-model-not-RF-acceptance';
digestProfile=profile;
if override, digestProfile.shared_normalization=normalization; end
compiled.input_sha256=link_correction.inputDigest(samples,model,digestProfile);
end
