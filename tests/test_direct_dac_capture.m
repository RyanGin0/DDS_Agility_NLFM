function tests=test_direct_dac_capture
tests=functiontests(localfunctions);
end

function setupOnce(testCase)
root=fileparts(fileparts(mfilename('fullpath')));
appRoot=fullfile(root,'MATLAB','app');
paths=radarlabPaths(appRoot);
testCase.addTeardown(@()path(paths));
testCase.TestData.root=appRoot;
end

function previous=radarlabPaths(root)
previous=path;
addpath(root,fullfile(root,'source','matlab'));
end

function testSingleRfProfileUsesDacReference(testCase)
for mode=["CW","LFM","NLFM"]
    c=rfConfig(char(mode));
    b=radarlab.compile(c,testCase.TestData.root);
    q=radarlab.measurementConfig(c,b);
    verifyTrue(testCase,q.measurement_reference_verified);
    verifyEqual(testCase,q.f0_hz,800e6,'AbsTol',1);
    verifyEqual(testCase,q.f1_hz,double(mode~="CW")*800e6+800e6,'AbsTol',1);
    verifyEqual(testCase,q.reference_frequency_hz,b.quantized_frequency_hz-8.55e9);
    verifyEqual(testCase,q.pulse_s,b.rf_channels{2}.duration_s);
    c.scope_reference_plane='chassis_rf';
    q=radarlab.measurementConfig(c,b);
    verifyTrue(testCase,q.measurement_reference_verified);
    verifyEqual(testCase,q.f0_hz,c.f0_hz);
end
end

function testLowerBandDacReference(testCase)
c=rfConfig('LFM');
c.f0_hz=7.65e9;c.f1_hz=6.85e9;
b=radarlab.compile(c,testCase.TestData.root);
q=radarlab.measurementConfig(c,b);
verifyTrue(testCase,q.measurement_reference_verified);
verifyEqual(testCase,[q.f0_hz q.f1_hz],[1600e6 800e6],'AbsTol',1);
verifyEqual(testCase,q.reference_frequency_hz,b.quantized_frequency_hz-6.05e9);
end

function testDualOrUnknownDacMappingIsUnverified(testCase)
c=rfConfig('LFM');
dual=c;dual.f0_hz=8.5e9;
compiled=radarlab.compile(c,testCase.TestData.root);
for b={radarlab.compile(dual,testCase.TestData.root),rmfield(compiled,'rf_channels')}
    q=radarlab.measurementConfig(c,b{1});
    verifyFalse(testCase,q.measurement_reference_verified);
end
c.scope_reference_plane='unknown';
q=radarlab.measurementConfig(c,compiled);
verifyFalse(testCase,q.measurement_reference_verified);
end

function testLowAmplitudeSweepWithPairedMarker(testCase)
for mode=["LFM","NLFM"]
    [c,q]=makeRecord(char(mode));
    result=radarlab.integrity(c,q);
    verifyEqual(testCase,result.coverage_fraction,1);
    verifyTrue(testCase,result.complete);
    verifyTrue(testCase,result.start_boundary_detected && result.end_boundary_detected);
end
end

function testDownloadedRecordClippingEvidence(testCase)
[c,q]=makeRecord('LFM');
c.metadata=rmfield(c.metadata,'adc_clipped_status');
c.metadata.channels{2}.record_evidence=struct('clipping_known',true,'clipped_status',0);
verifyTrue(testCase,radarlab.integrity(c,q).complete);
c.metadata.channels{2}.record_evidence.clipping_known=false;
verifyFalse(testCase,radarlab.integrity(c,q).complete);
end

function testMarkerAloneOrWrongSweepCannotConfirmPulse(testCase)
[c,q,noise,signal]=makeRecord('LFM');
c.voltage_v=noise;
verifyFalse(testCase,radarlab.integrity(c,q).complete);
c.voltage_v=noise+signal.*(c.time_s<.15*q.pulse_s | c.time_s>.85*q.pulse_s);
verifyFalse(testCase,radarlab.integrity(c,q).complete);
c.voltage_v=noise+flipud(signal);
verifyFalse(testCase,radarlab.integrity(c,q).complete);
c.voltage_v=noise+0.014*cos(2*pi*800e6*c.time_s);
verifyFalse(testCase,radarlab.integrity(c,q).complete);
end

function testMissingStaleOrMisalignedMarkerCannotConfirmPulse(testCase)
[c,q]=makeRecord('LFM');
stale=c;stale.metadata.capture_id='unrelated';
unaligned=c;unaligned.metadata.channels{2}.time_s=c.time_s+10/c.sample_rate_hz;
unarmed=c;unarmed.completion_verified=false;
noTrailing=c;noTrailing.metadata.channels{2}.voltage_v(c.time_s>=q.pulse_s)=0;
clipped=c;clipped.metadata.clipped=true;
markerClipped=c;markerClipped.metadata.adc_clipped_status=[0 1 0 0];
truncated=c;use=c.time_s<q.pulse_s;truncated.time_s=c.time_s(use);truncated.voltage_v=c.voltage_v(use);
for record={stale,unaligned,unarmed,noTrailing,clipped,markerClipped,truncated}
    verifyFalse(testCase,radarlab.integrity(record{1},q).complete);
end
end

function c=rfConfig(mode)
c=radarlab.defaults();
c.mode=mode;c.frequency_input='RF';
c.f0_hz=9.35e9;c.f1_hz=10.15e9;c.pulse_s=6e-6;c.pri_s=18e-6;
c.scope_reference_plane='direct_dac';
end

function [c,q,noise,signal]=makeRecord(mode)
q=radarlab.defaults();
q.mode=mode;q.f0_hz=800e6;q.f1_hz=1600e6;q.pulse_s=6e-6;q.pri_s=18e-6;
q.scope_reference_plane='direct_dac';q.measurement_reference_verified=true;
q.scope_trigger_source='CHANNEL';q.scope_trigger_channel=2;q.scope_trigger_slope='NEGative';
q.scope_capture_ch2=true;q.scope_signal_channel=1;q.scope_monitor_channel=2;q.scope_level_v=-.03;
fs=8e9;t=(-16000:79999)'/fs;T=q.pulse_s;delta=q.f1_hz-q.f0_hz;
degree=1+strcmp(mode,'NLFM');
q.reference_time_s=linspace(0,T,1024)';
q.reference_frequency_hz=q.f0_hz+delta*(q.reference_time_s/T).^degree;
cycles=q.f0_hz*t+delta*T*(t/T).^(degree+1)/(degree+1);
random=RandStream('mt19937ar','Seed',10);
noise=.006*randn(random,size(t));
signal=.014*cos(2*pi*cycles).*(t>=0 & t<T);
pulse=@(delay) exp(-max(t-delay,0)/.25e-6).*(t>=delay);
c=struct('time_s',t,'voltage_v',signal+noise,'sample_rate_hz',fs,'source','REAL_SCOPE', ...
    'capture_id','test-paired-record','completion_verified',true,'signal_channel',1);
signalRecord=struct('channel',1,'time_s',t,'voltage_v',c.voltage_v,'axis_interval_s',1/fs);
markerRecord=struct('channel',2,'time_s',t,'voltage_v',.06*(pulse(T)-pulse(0)), ...
    'axis_interval_s',1/fs);
c.metadata=struct('channels',{{signalRecord,markerRecord}},'capture_id',c.capture_id, ...
    'completion_verified',true,'clipped',false,'adc_clipped_status',zeros(1,4), ...
    'analog_bandwidth_hz',3e9,'bandwidth_verified',true);
end
