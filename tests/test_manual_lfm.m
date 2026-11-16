function tests=test_manual_lfm
% Exercise the standalone analysis helper without loading experimental data.
tests=functiontests(localfunctions);
end

function setupOnce(testCase)
root=fileparts(fileparts(mfilename('fullpath')));
source=fileread(fullfile(root,'MATLAB','analysis','main_linear.m'));
first=regexp(source,'(?m)^function est = lfmEstimateDelay\(','start','once');
assert(~isempty(first),'Test:AnalysisHelper','Standalone delay helper was not found.');
folder=tempname;mkdir(folder);
testCase.TestData.folder=folder;
testCase.TestData.previousPath=path;
file=fopen(fullfile(folder,'lfmEstimateDelay.m'),'w');
close=onCleanup(@()fclose(file)); %#ok<NASGU>
fwrite(file,source(first:end),'char');
clear close;
addpath(folder,'-begin');
end

function teardownOnce(testCase)
clear lfmEstimateDelay
path(testCase.TestData.previousPath);
delete(fullfile(testCase.TestData.folder,'lfmEstimateDelay.m'));
rmdir(testCase.TestData.folder);
end

function testCorrelationPeakUsesCorrelationIndex(testCase)
fs=1e9;f0=100e6;f1=200e6;tau=10e-6;
t=(0:round(tau*fs)-1)'/fs;
signal=cos(2*pi*(f0*t+.5*(f1-f0)/tau*t.^2));
delay=137;
record=[zeros(delay,1);signal;zeros(200,1)];
est=lfmEstimateDelay(record,fs,f0,f1,tau);
verifyEqual(testCase,est.CoarseDelay,delay,'AbsTol',.1);
verifyGreaterThan(testCase,est.CorrPeak,.9);
verifyLessThan(testCase,est.CorrPeak,1.1);
end
