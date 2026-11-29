function test_general_nlfm_measurement
% Exact analytic RF input to exercise the separate waveform measurement path.
root=fileparts(fileparts(mfilename('fullpath')));
addpath(fullfile(root,'MATLAB','app'));
fs=64e9; T=100e-6; rate=32/T;
index=(-6400:round(T*fs)+6400).';
time=index/fs;
inside=time>=0 & time<T;
y=zeros(size(time));
t=time(inside);
theta=2*pi*(9e9*t-2.5e9*sin(2*pi*rate*t)/(2*pi*rate));
y(inside)=.25*cos(theta);
tx=(0:640000)'/6.4e9;
reference=9e9-2.5e9*cos(2*pi*rate*tx);
seams=tx(find(diff(reference(1:end-1)>=9e9))+1);
cfg=struct('mode','NLFM','nlfm_model','general','pulse_s',T,'pulse_start_s',0, ...
    'f0_hz',6.5e9,'f1_hz',11.5e9,'reference_time_s',tx,'reference_frequency_hz',reference, ...
    'reference_crossing_time_s',seams,'analysis_origin_explicit',true,'measurement_reference_verified',true);
capture=struct('capture_id','SIM_NLFM_32','source','SIM','time_s',time, ...
    'voltage_v',y,'sample_rate_hz',fs,'completion_verified',true, ...
    'metadata',struct('adc_min_v',-1,'adc_max_v',1,'analog_bandwidth_hz',16e9));
r=radarlab.analyze(capture,cfg);
assert(r.valid && r.metrics.ideal_R2>=0.999999);
assert(r.metrics.covered_crossings==64 && r.metrics.expected_crossings==64);
assert(~r.metrics.seam_calibration_verified && ~r.metrics.general_nlfm_r2_met);
% Deliberate quadrature phase step in the upper band is diagnostic even
% when capture metadata declares completed independent seam calibration.
jumped=capture;
jumped.voltage_v(inside)=.25*cos(theta+(pi/2)*(cos(2*pi*rate*t)<=0));
jumped.metadata.nlfm_seam_calibration_verified=true;
step=radarlab.analyze(jumped,cfg);
assert(~step.metrics.general_nlfm_r2_met);
cfg.analysis_origin_explicit=false;
unbound=radarlab.analyze(capture,cfg);
assert(~unbound.metrics.general_nlfm_r2_met);
fprintf('NLFM_ESTIMATOR_PASS R2=%.12f rmse_Hz=%.3f window=%d crossings=%d\n', ...
    r.metrics.ideal_R2,r.metrics.ideal_rms_error_hz,r.parameters.window_samples,r.metrics.covered_crossings);
end
