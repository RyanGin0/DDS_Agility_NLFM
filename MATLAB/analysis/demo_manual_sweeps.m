%% LFM：选择本次采集的 experiment.mat
[lfmResult, lfmMetrics] = analyze_lfm();
disp(lfmMetrics);

%% NLFM：选择本次采集的 experiment.mat
[nlfmResult, nlfmMetrics] = analyze_nlfm();
disp(nlfmMetrics);
