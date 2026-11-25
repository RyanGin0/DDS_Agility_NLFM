function [result, metrics] = analyze_lfm(varargin)
%ANALYZE_LFM 使用质量分析界面的算法重新计算 LFM 采集数据。
%   analyze_lfm() 选择 experiment.mat，直接显示指标表。
%   [result, metrics] = analyze_lfm(fileOrFolder) 读取实验文件或采集目录。
%   [result, metrics] = analyze_lfm(capture) 分析 experiment.mat 中的 capture 结构。
%   [result, metrics] = analyze_lfm(voltage, fsHz, startHz, stopHz, pulseSeconds)
%   按实际采样率分析电压向量，起止频率与脉宽是参考值。
%   result 包含原始数值、轨迹、状态和警告；metrics 对应界面“指标｜值”。
[result, metrics] = manualSweepAnalysis('LFM', varargin{:});
if nargout == 0
    if ~isempty(metrics), disp(metrics); end
    clear result
end
end
