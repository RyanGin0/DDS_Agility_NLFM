function [report, trace] = analyzeStitch(capture, target, options)
%ANALYZESTITCH Analyze final-plane analytic IQ against one fixed global target.
% No per-path rephasing, fitted-reference substitution, gap filling or trimming.
% IQ extraction/downconversion is upstream and must preserve the common clock.
arguments
    capture (1,1) struct
    target (1,1) struct
    options (1,1) struct
end
fields={'time_s','iq_v','frequency_offset_hz','phase_sign','reference_plane', ...
    'capture_id','evidence_kind','signal_kind'};
if ~all(isfield(capture,fields)) || ~strcmp(capture.signal_kind,'analytic-iq') || ...
        ~any(strcmp(capture.evidence_kind,{'synthetic','measured'})) || ...
        ~strcmp(capture.reference_plane,target.reference_plane)
    error('LFMQuality:Capture','Require final-plane analytic IQ with explicit identity and orientation.');
end
for name={'frequency_offset_hz','phase_sign'}
    v=capture.(name{1});
    if ~isnumeric(v) || ~isreal(v) || ~isscalar(v) || ~isfinite(v)
        error('LFMQuality:Capture','Invalid frequency offset or phase sign.');
    end
end
if ~ismember(capture.phase_sign,[-1 1]) || ...
        ~(ischar(capture.capture_id) && isrow(capture.capture_id) && ~isempty(capture.capture_id))
    error('LFMQuality:Capture','Invalid capture identity/orientation.');
end
t=capture.time_s;z=capture.iq_v;
if ~isfloat(t) || ~isreal(t) || ~isvector(t) || numel(t)<8 || any(~isfinite(t)) || ...
        ~isfloat(z) || ~isvector(z) || numel(z)~=numel(t) || any(diff(t(:))<=0)
    error('LFMQuality:Capture','Finite increasing times and matching IQ vector required.');
end
t=double(t(:));z=double(z(:));dt=median(diff(t));
if any(abs(diff(t)-dt)>max(dt*1e-8,1e-15))
    error('LFMQuality:Sampling','Do not concatenate or retime missing raw samples; keep the uniform axis and validity mask.');
end
required={'seam_time_s','seam_window_s','min_amplitude_v','minimum_side_samples'};
if ~all(isfield(options,required)),error('LFMQuality:AnalysisOptions','Fixed seam/window and amplitude floor required.');end
for name=required
    v=options.(name{1});
    if ~isnumeric(v) || ~isreal(v) || ~isscalar(v) || ~isfinite(v)
        error('LFMQuality:AnalysisOptions','Analysis options must be finite scalars.');
    end
end
if options.seam_window_s<=0 || options.min_amplitude_v<=0 || options.minimum_side_samples<3 || ...
        fix(options.minimum_side_samples)~=options.minimum_side_samples || ...
        options.seam_time_s<=target.origin_s || options.seam_time_s>=target.origin_s+target.duration_s || ...
        options.seam_window_s>min(options.seam_time_s-target.origin_s,target.origin_s+target.duration_s-options.seam_time_s)
    error('LFMQuality:AnalysisOptions','Invalid seam, window, amplitude floor or sample requirement.');
end
[fref,phiRef]=lfm_correction.reference(t,target);
roi=t>=target.origin_s & t<target.origin_s+target.duration_s;
bb=fref-capture.frequency_offset_hz;
if any(abs(bb(roi))>=0.5/dt)
    error('LFMQuality:Sampling','Reference exceeds the declared analytic IQ Nyquist band.');
end
valid=isfinite(z) & abs(z)>=options.min_amplitude_v;
if isfield(capture,'sample_valid')
    v=capture.sample_valid;
    if ~islogical(v) || numel(v)~=numel(t),error('LFMQuality:Capture','Invalid raw sample-valid mask.');end
    valid=valid & v(:);
end
valid=valid & roi;
if nnz(valid)<6,error('LFMQuality:Coverage','Insufficient genuine valid ROI data.');end
% Dechirp by the command to avoid carrier phase wrapping. This does not fit it.
refBaseband=capture.phase_sign*(phiRef-2*pi*capture.frequency_offset_hz*(t-target.origin_s));
wrapped=capture.phase_sign*angle(z.*exp(-1i*refBaseband));
wrapped(~valid)=NaN; % Zero/invalid IQ has no observable phase, never plot it as 0.
unwrapped=nan(size(t));
starts=find(valid & ~[false;valid(1:end-1)]);ends=find(valid & ~[valid(2:end);false]);
for k=1:numel(starts)
    ix=starts(k):ends(k);unwrapped(ix)=unwrap(wrapped(ix));
end
adjacent=valid(1:end-1) & valid(2:end);
if nnz(adjacent)<3,error('LFMQuality:Coverage','Insufficient adjacent valid samples for frequency estimation.');end
mid=(t(1:end-1)+t(2:end))/2;
frequencyError=diff(unwrapped)/(2*pi*dt);
frequencyError(~adjacent)=NaN;
frequencyReference=lfm_correction.reference(mid,target);
globalError=frequencyError(adjacent);
report.schema='LFM-STITCH-ANALYSIS-1';report.capture_id=capture.capture_id;
report.evidence_kind=capture.evidence_kind;report.hardware_or_rf_acceptance=false;
report.reference_plane=target.reference_plane;report.target=target;report.options=options;
report.sample_interval_s=dt;report.frequency_offset_hz=capture.frequency_offset_hz;
report.phase_sign=capture.phase_sign;report.valid_samples=nnz(valid);
report.invalid_roi_samples=nnz(roi & ~valid);
report.roi_axis_complete=t(1)<=target.origin_s+dt/2 && t(end)>=target.origin_s+target.duration_s-1.5*dt;
report.coverage_pass=report.roi_axis_complete && report.invalid_roi_samples==0;
report.frequency_error_rms_hz=sqrt(mean(globalError.^2));
report.frequency_error_max_hz=max(abs(globalError));
report.frequency_intervals=nnz(adjacent);
report.phase_wrapped_rms_rad=sqrt(mean(wrapped(valid).^2));
report.phase_unwrapped_rms_rad=sqrt(mean(unwrapped(valid).^2));
report.phase_unwrapped_across_gaps_observable=isscalar(starts);
amplitude=abs(z);report.amplitude_ripple_db=20*log10(max(amplitude(valid))/min(amplitude(valid)));
% One GLOBAL diagnostic line. Its residual never replaces command error above.
fit=polyfit(mid(adjacent)-target.origin_s,globalError,1);
report.global_fit_frequency_offset_hz=fit(2);
report.global_fit_slope_error_hz_per_s=fit(1);
report.global_fit_slope_hz_per_s=(target.stop_hz-target.start_hz)/target.duration_s+fit(1);
left=valid & t>=options.seam_time_s-options.seam_window_s & t<options.seam_time_s;
right=valid & t>=options.seam_time_s & t<options.seam_time_s+options.seam_window_s;
report.seam_observable=nnz(left)>=options.minimum_side_samples && nnz(right)>=options.minimum_side_samples;
report.seam_frequency_jump_hz=NaN;report.seam_phase_jump_rad=NaN;
report.seam_amplitude_jump_db=NaN;report.seam_amplitude_jump_v=NaN;report.seam_gap_s=NaN;
report.seam_side_samples=[nnz(left) nnz(right)];
if report.seam_observable
    lfit=polyfit(t(left)-options.seam_time_s,unwrapped(left),1);
    rfit=polyfit(t(right)-options.seam_time_s,unwrapped(right),1);
    report.seam_frequency_jump_hz=(rfit(1)-lfit(1))/(2*pi);
    report.seam_phase_jump_rad=angle(exp(1i*(rfit(2)-lfit(2))));
    al=median(amplitude(left));ar=median(amplitude(right));
    report.seam_amplitude_jump_v=ar-al;report.seam_amplitude_jump_db=20*log10(ar/al);
    report.seam_gap_s=max(0,min(t(right))-max(t(left))-dt);
end
report.seam_phase_is_one_sided_extrapolation=true;
report.seam_gap_sampling_uncertainty_s=dt;
report.sfdr_db=[]; % Dechirped residual FFT is not a measured RF SFDR.
report.frequency_estimator='adjacent phase difference at sample midpoints; seam impulses included';
report.phase_estimator='fixed global command; circular plus contiguous unwrapped residual; no free per-path phase';
report.seam_estimator='fixed one-sided phase-error lines extrapolated to command seam; not applied to global data';
report.unwrap_assumption='Residual intersample phase must be below pi; aliased error cannot be certified from IQ alone';
phaseSteps=diff(unwrapped);
report.minimum_residual_phase_margin_rad=pi-max(abs(phaseSteps(adjacent)));
trace=table(t,roi,valid,fref,wrapped,unwrapped,amplitude, ...
    'VariableNames',{'time_s','roi','valid','reference_frequency_hz','phase_wrapped_rad','phase_unwrapped_rad','amplitude_v'});
trace.frequency_error_hz=[frequencyError;NaN];
trace.frequency_midpoint_s=[mid;NaN];trace.frequency_observed_hz=[frequencyReference+frequencyError;NaN];
end
