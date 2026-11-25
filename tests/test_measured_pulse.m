function tests=test_measured_pulse
tests=functiontests(localfunctions);
end

function setupOnce(testCase)
root=fileparts(fileparts(mfilename('fullpath')));
previous=path;
testCase.addTeardown(@()path(previous));
addpath(fullfile(root,'MATLAB','app'));
end

function testDescendingPulseWithDifferentSettings(testCase)
[c,q]=record();
a=radarlab.analyze(c,q);
m=a.measured_pulse;
verifyEqual(testCase,[m.start_frequency_hz m.end_frequency_hz],[150e6 60e6],'AbsTol',.5e6);
verifyEqual(testCase,m.width_s,41e-6,'AbsTol',.1e-6);
rows=radarlab.qualityRows(a);
verifyEqual(testCase,rows(1:3,1),{'实际起始频率（GHz）';'实际终止频率（GHz）';'实际脉宽（µs）'});
verifyEqual(testCase,str2double(rows(1:2,2)),[.15;.06],'AbsTol',.0005);
verifyEqual(testCase,str2double(rows{3,2}),41,'AbsTol',.1);
end

function testOnlyOneEdgeCaptured(testCase)
[c,q]=record();
keep=c.time_s<35e-6;
c.time_s=c.time_s(keep);
c.voltage_v=c.voltage_v(keep);
a=radarlab.analyze(c,q);
verifyEqual(testCase,a.measured_pulse.start_frequency_hz,150e6,'AbsTol',.5e6);
rows=radarlab.qualityRows(a);
verifyEqual(testCase,rows(2:3,2),{'未测得';'未测得'});
end

function testSeparateBurstsUseSamePulseAsFit(testCase)
[c,q]=record();
other=c.time_s>=55e-6 & c.time_s<75e-6;
c.voltage_v=c.voltage_v+double(other).*cos(2*pi*100e6*c.time_s);
a=radarlab.analyze(c,q);
verifyEqual(testCase,[a.measured_pulse.start_time_s a.measured_pulse.end_time_s], ...
    [3.6e-6 44.6e-6],'AbsTol',.1e-6);
end

function testAliasedSweepKeepsOnlyWidth(testCase)
[c,q]=record();q.f0_hz=850e6;q.f1_hz=940e6;
a=radarlab.analyze(c,q);rows=radarlab.qualityRows(a);
verifyEqual(testCase,rows(1:2,2),{'未测得';'未测得'});
verifyEqual(testCase,str2double(rows{3,2}),41,'AbsTol',.1);
end

function testOnlySweepModesShowPulseRows(testCase)
[c,q]=record();
c.voltage_v(:)=0;
for mode={'CW','HOP','LFM','NLFM'}
    q.mode=mode{1};
    a=radarlab.analyze(c,q);
    rows=radarlab.qualityRows(a);
    if any(strcmp(q.mode,{'LFM','NLFM'}))
        verifyEqual(testCase,rows(1:3,2),{'未测得';'未测得';'未测得'});
    else
        verifyFalse(testCase,any(strcmp(rows(:,1),'实际脉宽（µs）')));
    end
end
end

function [c,q]=record()
fs=1e9;
t=(-20000:84999)'/fs;
width=41e-6;
elapsed=t-3.6e-6;
on=elapsed>=0 & elapsed<width;
cycles=150e6*elapsed-.5*(90e6/width)*elapsed.^2;
c=struct('time_s',t,'sample_rate_hz',fs,'voltage_v',.3+double(on).*cos(2*pi*cycles), ...
    'source','SYNTHETIC','capture_id','measured-pulse','acquisition_origin','existing_scope_record');
q=struct('mode','LFM','f0_hz',145e6,'f1_hz',65e6,'pulse_s',50e-6,'pulse_start_s',0);
end
