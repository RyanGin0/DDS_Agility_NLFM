function [report,trace]=analyzeCapture(capture,mode,target,options)
%ANALYZECAPTURE Analyze declared analytic IQ, never reinterpret raw volts as IQ.
% Raw scope capture remains archived separately; IQ extraction/orientation must
% be supplied explicitly upstream. No fitted target, padding or RF PASS claim.
if strcmp(mode,'LFM_QUALITY')
    [report,trace]=lfm_correction.analyzeStitch(capture,target,options);return;
end
if ~strcmp(mode,'NLFM_DEMO'),error('Waveform:AnalysisMode','AGILE uses event timing and per-profile references; select the actual captured profile explicitly.');end
required={'time_s','iq_v','frequency_offset_hz','phase_sign','reference_plane','capture_id','evidence_kind','signal_kind'};
if ~all(isfield(capture,required)) || ~strcmp(capture.signal_kind,'analytic-iq') || ...
        ~ismember(capture.evidence_kind,{'measured','synthetic'})
    error('Waveform:AnalysisCapture','Declared measured/synthetic analytic IQ and orientation required.');
end
required={'origin_s','duration_s','start_hz','stop_hz','shape','reference_plane'};
if ~all(isfield(target,required)) || ~strcmp(capture.reference_plane,target.reference_plane) || ...
        ~strcmp(target.shape,'quadratic')
    error('Waveform:AnalysisTarget','Quadratic-frequency target and matching reference plane required.');
end
validateattributes([target.origin_s target.duration_s target.start_hz target.stop_hz],{'numeric'},{'vector','finite','real'});
if target.duration_s<=0 || min(target.start_hz,target.stop_hz)<0,error('Waveform:AnalysisTarget','Positive duration and nonnegative frequencies required.');end
if ~isfield(target,'phase0_rad'),target.phase0_rad=0;end
validateattributes(target.phase0_rad,{'numeric'},{'scalar','finite','real'});
validateattributes(capture.frequency_offset_hz,{'numeric'},{'scalar','finite','real'});
validateattributes(capture.phase_sign,{'numeric'},{'scalar','integer','nonzero','>=',-1,'<=',1});
validateattributes(options.min_amplitude_v,{'numeric'},{'scalar','finite','positive'});
t=double(capture.time_s(:));z=double(capture.iq_v(:));
if numel(t)<8 || numel(z)~=numel(t) || any(~isfinite(t)) || any(diff(t)<=0),error('Waveform:AnalysisCapture','Matching increasing timestamps and IQ required.');end
dt=median(diff(t));
if any(abs(diff(t)-dt)>max(1e-15,dt*1e-8)),error('Waveform:AnalysisSampling','Missing samples must retain original clock positions; no retiming.');end
[frequency,phase]=reference(t,target);
roi=t>=target.origin_s & t<target.origin_s+target.duration_s;
if any(abs(frequency(roi)-capture.frequency_offset_hz)>=0.5/dt),error('Waveform:AnalysisSampling','Reference outside declared analytic-IQ Nyquist band.');end
valid=isfinite(z) & abs(z)>=options.min_amplitude_v & roi;
if isfield(capture,'sample_valid')
    if ~islogical(capture.sample_valid) || numel(capture.sample_valid)~=numel(t),error('Waveform:AnalysisCapture','Invalid raw validity mask.');end
    valid=valid & capture.sample_valid(:);
end
refPhase=capture.phase_sign*(phase-2*pi*capture.frequency_offset_hz*(t-target.origin_s));
residual=capture.phase_sign*angle(z.*exp(-1i*refPhase));residual(~valid)=NaN;
unwrapped=nan(size(t));begins=find(valid & ~[false;valid(1:end-1)]);ends=find(valid & ~[valid(2:end);false]);
for k=1:numel(begins),ix=begins(k):ends(k);unwrapped(ix)=unwrap(residual(ix));end
adjacent=valid(1:end-1) & valid(2:end);
if nnz(adjacent)<3,error('Waveform:AnalysisCoverage','Insufficient genuine adjacent valid samples.');end
errorHz=diff(unwrapped)/(2*pi*dt);errorHz(~adjacent)=NaN;
mid=(t(1:end-1)+t(2:end))/2;[fmid,~]=reference(mid,target);
report=struct('schema','NLFM-CAPTURE-ANALYSIS-1','capture_id',capture.capture_id, ...
    'evidence_kind',capture.evidence_kind,'hardware_or_rf_acceptance',false,'target',target, ...
    'reference_plane',capture.reference_plane,'invalid_roi_samples',nnz(roi & ~valid), ...
    'roi_axis_complete',t(1)<=target.origin_s+dt/2 && t(end)>=target.origin_s+target.duration_s-1.5*dt, ...
    'frequency_error_rms_hz',sqrt(mean(errorHz(adjacent).^2)), ...
    'frequency_error_max_hz',max(abs(errorHz(adjacent))), ...
    'phase_wrapped_rms_rad',sqrt(mean(residual(valid).^2)),'sample_interval_s',dt);
report.coverage_pass=report.roi_axis_complete && report.invalid_roi_samples==0;
trace=struct('time_s',t,'sample_valid',valid,'target_frequency_hz',frequency, ...
    'phase_error_rad',unwrapped,'frequency_time_s',mid,'frequency_reference_hz',fmid, ...
    'frequency_error_hz',errorHz,'frequency_observed_hz',fmid+errorHz);
end

function [f,phase]=reference(t,target)
u=t-target.origin_s;f0=target.start_hz;d=target.stop_hz-f0;T=target.duration_s;
f=f0+d*(u/T).^2;phase=2*pi*(f0*u+d*u.^3/(3*T^2));
phase=phase+target.phase0_rad;
end
