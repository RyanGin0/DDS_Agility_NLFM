function result = analyzeCapture(capture, origin, expectedMode)
% Resolve the acquisition-specific reference for both GUI and manual analysis.
if isfield(capture,'measurement_config')
    cfg = capture.measurement_config;
else
    assert(all(isfield(capture,{'config','compiled'})),'Radar:ManualCapture', ...
        '采集缺少测量参考，请选用对应的 experiment.mat。');
    cfg = radarlab.measurementConfig(capture.config,capture.compiled);
end
if nargin >= 3
    assert(strcmpi(cfg.mode,expectedMode),'Radar:ManualMode', ...
        '采集记录的模式为 %s，请使用对应的手动分析入口。',cfg.mode);
end
if ~isempty(origin)
    cfg.pulse_start_s = origin;
    cfg.analysis_origin_explicit = true;
end
result = radarlab.analyze(capture,cfg);
end
