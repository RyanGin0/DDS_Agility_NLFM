function [config,compiled]=compileSampleAlignedPair(config,baseline,cfg,options)
%COMPILESAMPLEALIGNEDPAIR Preserve raw F/K and compile H/manual/fractional once in LUT.
% The numeric baseline has isolated ordered slots. Actual fine scheduling and
% RF target are carried separately; neither a free phase fit nor time retiming
% is used to claim target agreement.
mapping=lfm_correction.validatePhaseReference(lfm_correction.validateMapping(cfg.quality.mapping));target=cfg.quality.target;
models=cfg.quality.models;fs=6.4e9;
amplitudePolicy='legacy';if isfield(options,'amplitude_policy'),amplitudePolicy=char(options.amplitude_policy);end
% Migrate the former smoothed policy without modifying original H samples.
if strcmp(amplitudePolicy,'smooth5_fullscale'),amplitudePolicy='raw_fullscale';end
assert(ismember(amplitudePolicy,{'legacy','raw_fullscale'}),'LFMQuality:AmplitudePolicy','Unknown amplitude policy');
fullscale=strcmp(amplitudePolicy,'raw_fullscale');
smoothing=cell(1,2); % Empty: original complex H goes directly to interpolation.
if ~isfield(baseline,'config') || ~isequal(baseline.config,config)
    error('LFMQuality:Baseline','Unmodified validated F/K configuration required');
end
required={'hold_cycles','profile','phase_trim_rad','delay_phase_trim_s','delay_anchor_hz'};
if ~all(isfield(options,required)),error('LFMQuality:Options','Complete quality options required');end
advances=zeros(1,2);rfPhaseTrim=zeros(1,2);
for c=1:2
    if isfield(cfg.ch(c),'advance_ps'),advances(c)=cfg.ch(c).advance_ps*1e-12;end
    if isfield(cfg.ch(c),'phase_trim_deg') && ~isempty(cfg.ch(c).phase_trim_deg)
        validateattributes(cfg.ch(c).phase_trim_deg,{'numeric'},{'scalar','real','finite'});
        rfPhaseTrim(c)=cfg.ch(c).phase_trim_deg;
    end
end
policy='extra_residual';
if any(advances~=0)
    if ~isfield(options,'delay_model_policy') || ~ismember(string(options.delay_model_policy),["extra_residual","includes_requested_advance"])
        error('LFMQuality:DelayGauge','Nonzero advance requires delay_model_policy: extra_residual or includes_requested_advance; never double-count H delay');
    end
    policy=options.delay_model_policy;
end
starts=round([cfg.ch.delay_us]*fs/1e6);coarse=round(advances*fs);residual=advances-coarse/fs;
actualStarts=starts-coarse;commonShift=max(0,-min(actualStarts));actualStarts=actualStarts+commonShift;
responses=cell(1,2);effective=cell(1,2);trajectories=cell(1,2);
for c=1:2
    name=sprintf('ch%d',c-1);ch=config.(name);map=mapping.ch(c);
    if ~cfg.ch(c).enabled,responses{c}=Inf;continue,end
    local=(0:double(ch.length_words)*16-1)'/fs;nominal=starts(c)/fs+local;
    emit=actualStarts(c)/fs+local;
    shifted=nominal+residual(c);
    [rf,rfPhase]=lfm_correction.reference(shifted,target);
    % Only emitted samples require calibrated H. The final hardware word
    % may have masked lanes, and the exclusive end is not an output sample.
    validSamples=round(cfg.ch(c).width_us*6400);
    assert(validSamples>=1 && validSamples<=numel(rf),'LFMQuality:Samples','Invalid quality sample count');
    modelFrequency=rf;
    modelFrequency(validSamples+1:end)=rf(validSamples);
    if map.nyquist_zone~=cfg.dac.nyquist(c)
        error('LFMQuality:Nyquist','Mapping must match the selected DAC image');
    end
    imageFrequency=(rf-map.rf_offset_hz)/map.frequency_sign;
    band=(map.nyquist_zone-[1 0])*fs/2;
    if min(imageFrequency)<band(1) || max(imageFrequency)>band(2)
        error('LFMQuality:Nyquist','Shifted global RF target is outside the declared DAC image');
    end
    k=double(ch.k_cw);if k>=2^31,k=k-2^32;end
    f0=double(ch.f_cw)*fs/2^32;slope=2*k*fs^2/2^48;
    analytic=2*pi*(f0*local+.5*slope*local.^2);
    % Current sample-aligned phase begins at n=0. The legacy accumulator deliberately emits
    % one PINC on its first valid sample, so its output phase is not the sample-aligned
    % raw baseline. Use the same F/K analytic polynomial as the segment core;
    % Q32 rounding contributes at most half an LSB (below phase16 precision).
    lifted=analytic;
    m=models{c};binding=struct('link_id',mapping.link_id,'sample_rate_hz',fs,'word_rate_hz',400e6, ...
        'reference_plane',mapping.reference_plane,'channel',map);
    if ~isfield(m,'metadata') || ~isfield(m.metadata,'quality_binding') || ~isequaln(binding,m.metadata.quality_binding)
        error('LFMQuality:ModelBinding','Model binding/mapping changed');
    end
    % Never extrapolate H for any valid sample, including fractional delay.
    response=link_correction.evaluateLink(m,modelFrequency);responses{c}=response;
    responseForCompile=m.response(:);
    if strcmp(policy,'includes_requested_advance')
        % The explicitly applied hybrid advance owns this bulk phase delay.
        % Remove it from H before inversion, including the RF carrier anchor.
        responseForCompile=responseForCompile.*exp(1i*2*pi*double(m.freq_hz(:))*advances(c));
    end
    gain=cfg.ch(c).amplitude;validateattributes(gain,{'numeric'},{'scalar','real','finite','>=',0,'<=',1});
    if gain==0,gain=1;end
    effective{c}=link_correction.linkModel(m.freq_hz,abs(responseForCompile)/gain.* ...
        exp(1i*map.phase_sign*unwrap(angle(responseForCompile))),m.metadata);
    % LO phase_offset_rad is declared at actual DAC frame t_emit=0, as in
    % the FAST compiler. origin_s belongs only to the RF trajectory integral.
    % This frame-relative declaration does not bind an external LO epoch.
    loPhase=2*pi*map.rf_offset_hz*emit+map.phase_offset_rad;
    desired=(rfPhase-loPhase)/map.phase_sign+cfg.ch(c).phase_deg*pi/180+options.phase_trim_rad(c) ...
        -2*pi*(rf-options.delay_anchor_hz)*options.delay_phase_trim_s(c);
    % The optional trim is declared in RF coordinates, unlike the existing
    % DAC manual phase and options.phase_trim_rad. Apply its sign exactly once.
    if rfPhaseTrim(c)~=0,desired=desired+map.phase_sign*rfPhaseTrim(c)*pi/180;end
    trajectories{c}=struct('baseline_phase_rad',lifted,'target_phase_rad',desired,'frequency_hz',modelFrequency,'kind','LFM');
end
normalization=min([min(abs(responses{1})) min(abs(responses{2}))]);
if fullscale,normalization=Inf;end
% Reconstructing a complex response after removing the declared bulk delay
% can change its magnitude by an IEEE rounding unit. Evaluate the same
% effective model/frequency vectors used by compileChannel so its unchanged
% no-clipping guard receives a valid shared normalization.
for c=1:2
    if ~cfg.ch(c).enabled,continue,end
    effectiveResponse=link_correction.evaluateLink(effective{c},trajectories{c}.frequency_hz);
    normalization=min(normalization,min(abs(effectiveResponse)));
end
clear effectiveResponse;
compiled=struct('schema','LFM-QUALITY-V108-3','mapping',mapping,'target',target,'options',options, ...
    'delay_model_policy',policy,'coarse_advance_samples',coarse,'residual_advance_s',residual, ...
    'common_origin_shift_samples',commonShift,'shared_normalization',normalization, ...
    'phase_trim_deg',rfPhaseTrim, ...
    'phase_reference','dac_frame','phase_reference_origin','actual DAC frame t_emit=0', ...
    'target_origin_semantics','origin_s shifts only the RF trajectory integral', ...
    'external_lo_epoch','NOT_BOUND','hardware_or_rf_acceptance',false,'channels',{{}});
compiled.amplitude_policy=amplitudePolicy;compiled.amplitude_smoothing=smoothing;
compiled.amplitude_metrics_reference='original unsmoothed H; shared fullscale normalization does not establish measured flatness';
config.dpd_enable=1;
for c=1:2
    if ~cfg.ch(c).enabled
        name=sprintf('ch%d',c-1);ch=config.(name);ch.lut_entries=uint32(0);ch.lut_length=uint32(1);ch.lut_hold_cycles=ch.length_words;config.(name)=ch;
        compiled.channels{c}=struct('enabled',false,'lut_entries',uint32(0),'lut_length',uint32(1),'lut_hold_cycles',ch.length_words,'evidence_kind','disabled-channel-no-H-evaluation');continue
    end
    % Finest hardware update spacing that fits the per-channel LUT capacity.
    % Saved model hold/profile are provenance, not pulse-width acceptance gates.
    requestedHold=double(options.hold_cycles(c));
    words=numel(trajectories{c}.frequency_hz)/16;
    hold=max(1,ceil(words/65536));
    cc=link_correction.compileChannel(trajectories{c},effective{c},hold,options.profile,normalization,false);
    attempts=hold;
    cc.requested_hold_cycles=requestedHold;
    cc.attempted_hold_cycles=attempts;
    cc.resolution_adapted=hold~=requestedHold;
    if cfg.ch(c).amplitude==0,cc.lut_entries=bitand(cc.lut_entries,uint32(65535));end
    ch=config.(sprintf('ch%d',c-1));ch.lut_entries=cc.lut_entries;ch.lut_length=cc.lut_length;ch.lut_hold_cycles=cc.lut_hold_cycles;
    config.(sprintf('ch%d',c-1))=ch;compiled.channels{c}=cc;
end
end
