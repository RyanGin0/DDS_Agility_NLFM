function [result, metrics] = manualSweepAnalysis(mode, source, varargin)
%MANUALSWEEPANALYSIS 将手动输入整理为采集记录，调用界面的同一套分析算法。
% source 可以是电压向量、capture 结构、实验文件或采集目录。
% 电压向量需要额外提供采样率、参考起止频率（Hz）和脉宽（秒）。

analysisDir = fileparts(fileparts(mfilename('fullpath')));
appDir = fullfile(fileparts(analysisDir), 'app');
addpath(appDir, '-begin');

if nargin == 1
    paths = radarlab.Paths.get(appDir);
    [file, folder] = uigetfile('*.mat', '选择采集目录中的 experiment.mat', ...
        fullfile(paths.data_dir, 'experiment.mat'));
    if isequal(file, 0)
        result = [];
        metrics = table();
        return
    end
    source = fullfile(folder, file);
end

pulseOriginSeconds = [];
if isnumeric(source)
    assert(numel(varargin) == 4, 'Radar:ManualArguments', ...
        '电压向量后须依次提供采样率、起始频率、终止频率（Hz）与脉宽（秒）。');
    capture = captureFromVoltage(mode, source, varargin{:});
else
    assert(isempty(varargin), 'Radar:ManualArguments', '实验记录自带测量参数。');
    if isstruct(source)
        capture = source;
    else
        [capture, pulseOriginSeconds] = loadExperiment(source);
    end
end

requiredFields = {'time_s', 'voltage_v', 'sample_rate_hz', 'source', 'capture_id'};
assert(isstruct(capture) && isscalar(capture) && all(isfield(capture, requiredFields)), ...
    'Radar:ManualCapture', '需要带时间轴和参考配置的 capture；请选用同次采集的 experiment.mat。');
result = radarlab.analyzeCapture(capture, pulseOriginSeconds, mode);
metrics = cell2table(radarlab.qualityRows(result), 'VariableNames', {'指标', '值'});
end

function capture = captureFromVoltage(mode, voltage, sampleRateHz, startHz, stopHz, pulseWidthSeconds)
validateattributes(voltage, {'numeric'}, {'vector', 'real', 'nonempty'});
validateattributes(sampleRateHz, {'numeric'}, {'scalar', 'real', 'finite', 'positive'});
validateattributes(pulseWidthSeconds, {'numeric'}, {'scalar', 'real', 'finite', 'positive'});
validateattributes(startHz, {'numeric'}, {'scalar', 'real', 'finite', 'nonnegative'});
validateattributes(stopHz, {'numeric'}, {'scalar', 'real', 'finite', 'nonnegative'});

% 扫频参考参数与实测电压分开保存；向量的首个样本对应 0 秒。
config = struct('mode', mode, 'f0_hz', double(startHz), 'f1_hz', double(stopHz), ...
    'pulse_s', double(pulseWidthSeconds), 'pulse_start_s', 0, 'nlfm_model', 'quadratic');
sampleRateHz = double(sampleRateHz);
timeSeconds = (0:numel(voltage)-1)' / sampleRateHz;
capture = struct('voltage_v', voltage(:), 'time_s', timeSeconds, ...
    'sample_rate_hz', sampleRateHz, 'source', 'MANUAL', 'capture_id', radarlab.id(), ...
    'acquisition_origin', 'existing_scope_record', 'measurement_config', config);
end

function [capture, pulseOriginSeconds] = loadExperiment(filePath)
assert(ischar(filePath) || (isstring(filePath) && isscalar(filePath)), ...
    'Radar:ManualArguments', '请提供实验文件、采集目录或 capture 结构。');
if isfolder(filePath)
    filePath = fullfile(filePath, 'experiment.mat');
end
assert(isfile(filePath), 'Radar:ManualFile', '找不到实验文件 %s。', filePath);

variables = who('-file', filePath);
assert(ismember('capture', variables), 'Radar:ManualCapture', '请选择含 capture 的 experiment.mat。');
toLoad = variables(ismember(variables, {'capture', 'analysis'}));
saved = load(filePath, toLoad{:});
capture = saved.capture;

% 始终重新分析。只有同一次采集手动指定过脉冲起点时，才沿用该起点。
pulseOriginSeconds = [];
if ~isfield(saved, 'analysis') || ~isstruct(saved.analysis)
    return
end
previous = saved.analysis;
if ~all(isfield(previous, {'input_config', 'capture_id'})) || ...
        ~isfield(capture, 'capture_id') || ~strcmp(previous.capture_id, capture.capture_id)
    return
end
config = previous.input_config;
if isfield(config, 'analysis_origin_explicit') && config.analysis_origin_explicit
    pulseOriginSeconds = config.pulse_start_s;
end
end
