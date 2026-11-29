function b = compileGeneralNLFM(c,root)
%COMPILEGENERALNLFM Compile a custom RF frequency trajectory for preview or load.
paths=radarlab.Paths.get(root);
addpath(paths.matlab_source_dir);
cap=radarlab.capabilities(root);
validateattributes(c.pri_s,{'double'},{'scalar','finite','>=',c.pulse_s,'<=',cap.pri_max_s});
pri=round(c.pri_s*400e6);
assert(abs(pri-c.pri_s*400e6)<1e-6,'Radar:NLFMPRI','PRI must use the 2.5 ns grid.');
f=radarlab.nlFMInput(c);
args={'InitialPhaseTurns',c.phase_deg/360};
comp=c.compensation_enabled; modelHash='';
gain={uint32([]),uint32([])}; hold=[0 0];
if comp
    modelFile=radarlab.Paths.model(root,c.quality_file);
    assert(isfile(modelFile),'Radar:NLFMCalibration','Select a bound RF calibration file.');
    data=load(modelFile,'quality');
    file=fopen(modelFile,'rb');assert(file>=0,'Radar:NLFMCalibration','Cannot read the calibration file.');
    cleanup=onCleanup(@() fclose(file));modelHash=lower(sha256_hex_compat(fread(file,inf,'*uint8')));clear cleanup
    models=data.quality.models; mapping=lfm_correction.validateMapping(data.quality.mapping);
    assert(isequal([mapping.ch.rf_offset_hz],cap.rf_lo_hz) && ...
        all([mapping.ch.phase_sign]==1) && all([mapping.ch.nyquist_zone]==1), ...
        'Radar:NLFMCalibration','The model RF mapping must match the dual-LO DAC configuration.');
    for ch=1:2
        model=models{ch};
        binding=struct('link_id',mapping.link_id,'sample_rate_hz',mapping.sample_rate_hz, ...
            'word_rate_hz',mapping.word_rate_hz,'reference_plane',mapping.reference_plane,'channel',mapping.ch(ch));
        assert(isfield(model.metadata,'quality_binding') && isequaln(binding,model.metadata.quality_binding), ...
            'Radar:NLFMCalibration','Channel %d model binding differs from its mapping.',ch-1);
    end
    args=[args,{'InversePhaseTurns',@inversePhase}];
end
p=radarlab.fitNLFM(f,c.pulse_s,args{:});
assert(pri>=p.wordCount,'Radar:NLFMPRI','PRI must cover all emitted words.');
if comp
    % Reserve wire payload for both descriptor streams and schedule.
    maxEntries=floor((586368-272-88*(sum(p.enabled)*numel(p.wordStart)+sum(~p.enabled))-8*numel(p.mask))/4);
    h=max(1,ceil(p.wordCount/min(65536,floor((maxEntries-2)/sum(p.enabled)))));
    owners=1+(p.referenceHz(1:end-1)>=9e9);
    magnitude=cell(1,2); normGain=Inf;
    for ch=find(p.enabled)
        band=models{ch}.metadata.valid_band_hz;
        rf=p.referenceHz(1:end-1);
        active=owners==ch;
        assert(all(rf(active)>=band(1) & rf(active)<=band(2)), ...
            'Radar:NLFMCalibration','Active RF frequencies exceed channel %d calibration.',ch-1);
        rf=min(max(rf,band(1)),band(2));
        magnitude{ch}=abs(link_correction.evaluateLink(models{ch},rf));
        normGain=min(normGain,min(magnitude{ch}(active)));
    end
    for ch=1:2
        if p.enabled(ch)
            start=(0:h:p.wordCount-1)'*16;
            middle=(start+1+min(start+16*h,p.sampleCount))/2;
            amp=min(1,normGain./interp1((1:p.sampleCount)',magnitude{ch},middle,'linear'));
            gain{ch}=bitshift(uint32(dac_math.quantizeAmplitude(amp)),16);
            hold(ch)=h;
        else
            gain{ch}=uint32(hex2dec('FFFF0000'));
            hold(ch)=p.wordCount;
        end
    end
end
packet=radarlab.packNLFM(p,pri,c.amplitude,gain,hold);
[settings,cfg]=radarlab.settings(c,root);
if comp,settings.quality_file=modelFile;end
cfg.general_nlfm=true;
q=c;
q.f0_hz=min(p.referenceHz);q.f1_hz=max(p.referenceHz);
q.pulse_start_s=0;
q.reference_time_s=p.referenceTimeS;q.reference_frequency_hz=p.referenceHz;
owner=p.referenceHz(1:end-1)>=9e9;
q.reference_crossing_time_s=p.referenceTimeS(find(diff(owner)~=0)+1);
q.scope_reference_plane='chassis_rf';q.measurement_reference_verified=true;
k=unique(round(linspace(1,p.sampleCount-1,min(4096,p.sampleCount-1))));
report=rmfield(p,{'phase32','referenceHz','referenceTimeS','actualMeanHz'});
report.sample_rate_hz=cap.sample_rate_hz;
report.compensation=comp;
report.required_abi_version=hex2dec('00030004');
cfg.general_nlfm_packet=packet;
cfg.general_nlfm_report=report;
b=struct('settings',settings,'cfg',cfg,'config',c,'mode','NLFM','source','OFFLINE_COMPILED', ...
    'compensation_model_sha256',modelHash,'packet',packet,'packet_is_transport_frame',true,'rf_target',true,'analysis_config',q,'report',report, ...
    'reference_time_s',p.referenceTimeS(k),'reference_frequency_hz',p.referenceHz(k), ...
    'quantized_frequency_hz',p.actualMeanHz(k),'actual_pulse_s',c.pulse_s, ...
    'actual_start_hz',p.actualMeanHz(1),'actual_end_hz',p.actualMeanHz(end), ...
    'preview_time_s',[],'preview_voltage_v',[], ...
    'summary',sprintf('通用 NLFM  ·  每路 %d 段  ·  R² %.12f  ·  频率 RMSE %.4g Hz', ...
        numel(p.wordLength),p.r2,p.rmseHz));

    function turns=inversePhase(ch,rf)
        model=models{ch};
        axis=unwrap(angle(model.response(:)))/(2*pi);
        % Extrapolation only extends the muted channel phase. Active RF
        % samples are admitted against the bound calibration band below.
        turns=-interp1(model.freq_hz(:),axis,rf,'linear','extrap')-mapping.ch(ch).phase_offset_rad/(2*pi);
    end
end
