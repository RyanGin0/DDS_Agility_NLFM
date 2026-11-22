% 运行前将 load 的路径改为实际 raw_scope.mat；核对主通道、采样率和扫频参数。
clc
clear
close all

load("C:/Users/RyanGin/Desktop/DDS_MATLAB_Release_1109/app/data/sessions/NLFM_new/raw_scope.mat");

sig = capture.channels{1,1}.voltage_v;

% 必须填写这次采集的实际采样率。
fs = 40e9;  % 示例，按示波器实际值修改

% 示例参数为 6.5–11.5 GHz、100 us。
[R2, info] = nlfm_similarity(sig, fs, 6.5, 11.5, 100);

fprintf('NLFM 相似度 R² = %.17g\n', R2);

figure;
plot(info.time_us, info.measured_GHz, '.', ...
    info.time_us, info.reference_GHz, '-');
xlabel('脉冲内时间 / μs');
ylabel('频率 / GHz');
legend('实测轨迹','理想二次 NLFM','Location','best');
grid on;

function [R2, info] = nlfm_similarity(sig, fs, f0GHz, f1GHz, pulseUs)
%NLFM_SIMILARITY 二次 NLFM 实测瞬时频率与理想轨迹的 R²。
%
% 输入
%   sig       示波器采集的实数电压向量
%   fs        示波器实际采样率，Hz
%   f0GHz     起始 RF 频率，GHz
%   f1GHz     终止 RF 频率，GHz
%   pulseUs   脉宽，us
%
% 输出
%   R2        相似度，越接近 1 越好，可以为负值
%   info      对齐结果、有效轨迹、参考轨迹和覆盖率
%
% 采用二次 NLFM 模型，只优化时间平移。
% 使用 MATLAB 基础函数，无需 Signal Processing Toolbox。

    validateattributes(sig, {'numeric'}, ...
        {'real','vector','finite','nonempty'}, mfilename, 'sig');
    validateattributes(fs, {'numeric'}, ...
        {'real','scalar','finite','positive'});
    validateattributes(f0GHz, {'numeric'}, ...
        {'real','scalar','finite','positive'});
    validateattributes(f1GHz, {'numeric'}, ...
        {'real','scalar','finite','positive'});
    validateattributes(pulseUs, {'numeric'}, ...
        {'real','scalar','finite','positive'});

    f0 = double(f0GHz) * 1e9;
    f1 = double(f1GHz) * 1e9;
    T = double(pulseUs) * 1e-6;
    B = f1 - f0;
    fs = double(fs);

    assert(B ~= 0, 'NLFM:Bandwidth', '起止频率必须不同。');
    assert(max(f0,f1) < fs/2, 'NLFM:Sampling', ...
        '目标频率超过奈奎斯特范围，请检查实际采样率。');

    sampleCount = numel(sig);
    assert(sampleCount >= 1024, 'NLFM:Length', ...
        '有效样本不足，至少需要 1024 点。');

    % 依据最大扫频斜率选择窗长，同时限制计算量。
    desiredWindow = fs * sqrt(T / (2*abs(B)));
    maxWindow = min([8192, floor(sampleCount/8), floor(fs*T/8)]);
    assert(maxWindow >= 64, 'NLFM:Resolution', ...
        '当前采样条件不足以提取脉冲内的频率轨迹。');

    N = 2^floor(log2(min(maxWindow, max(64,desiredWindow))));
    nfft = 4*N;
    hop = max(1, floor(N/4));

    frameCount = floor((sampleCount-N)/hop) + 1;
    starts = 1 + (0:frameCount-1)*hop;
    if frameCount > 4096
        starts = unique(round(linspace(1, sampleCount-N+1, 4096)));
    end

    window = 0.5 - 0.5*cos(2*pi*(0:N-1)'/N);
    frequency = (0:nfft/2)' * fs/nfft;
    times = ((starts(:)-1) + (N-1)/2) / fs;

    ridge = nan(size(times));
    prominence = zeros(size(times));
    energy = zeros(size(times));

    % 全正频率搜索，保留实际信号的主轨迹。
    for k = 1:numel(starts)
        x = double(sig(starts(k):starts(k)+N-1));
        x = x(:) - mean(x);
        energy(k) = sqrt(mean(x.^2));

        magnitude = abs(fft(x.*window, nfft));
        magnitude = magnitude(1:nfft/2+1);
        magnitude(1) = 0;

        [peak, index] = max(magnitude);
        noise = median(magnitude(2:end));
        prominence(k) = 20*log10(max(peak,realmin) / ...
                                max(noise,realmin));

        if index > 1 && index < numel(magnitude) && peak > 0
            local = log(max(magnitude(index-1:index+1),realmin));
            denominator = local(1)-2*local(2)+local(3);
            offset = 0;
            if denominator < 0
                offset = max(-0.5,min(0.5, ...
                    0.5*(local(1)-local(3))/denominator));
            end
            ridge(k) = frequency(index) + offset*fs/nfft;
        end
    end

    good = isfinite(ridge) & prominence >= 12 & ...
           energy >= 0.15*max(energy);

    % 去除孤立跳点。
    localMedian = movmedian(ridge,5,'omitnan');
    good = good & abs(ridge-localMedian) <= ...
                  max(4*fs/N,0.1*abs(B));

    % 自动选取一次连续扫频，避免混入多个周期。
    normalizedFrequency = (ridge-f0)/B;
    indices = find(good & normalizedFrequency >= 0 & ...
                          normalizedFrequency <= 1);
    assert(numel(indices) >= 8, 'NLFM:Trajectory', ...
        '目标频带内的有效轨迹不足，请检查频率参数和信号。');

    frameStep = median(diff(times));
    breaks = find(diff(times(indices)) > 3*frameStep | ...
                  sign(B)*diff(ridge(indices)) < -0.15*abs(B));
    boundaries = [1; breaks+1; numel(indices)+1];

    selected = [];
    bestDuration = -Inf;
    for k = 1:numel(boundaries)-1
        candidate = indices(boundaries(k):boundaries(k+1)-1);
        duration = times(candidate(end))-times(candidate(1));
        span = max(ridge(candidate))-min(ridge(candidate));

        if numel(candidate) >= 8 && duration >= 0.1*T && ...
                span >= 0.1*abs(B) && duration > bestDuration
            selected = candidate;
            bestDuration = duration;
        end
    end
    assert(~isempty(selected), 'NLFM:Pulse', ...
        '没有识别到足够长的单次扫频片段。');

    measured = ridge(selected);
    measuredTime = times(selected);

    % 由二次模型反解时间，估计起点，再只优化时间平移。
    initialOrigin = median(measuredTime/T - ...
                           sqrt((measured-f0)/B));
    objective = @(origin) mean(((measured - ...
        (f0+B*(measuredTime/T-origin).^2))/abs(B)).^2);

    options = optimset('Display','off','TolX',1e-8);
    origin = fminbnd(objective, initialOrigin-0.1, ...
                    initialOrigin+0.1, options);

    relativeTime = measuredTime-origin*T;
    inside = relativeTime >= 0 & relativeTime <= T;
    relativeTime = relativeTime(inside);
    measured = measured(inside);

    assert(numel(measured) >= 8, 'NLFM:Alignment', ...
        '自动对齐后有效轨迹不足。');

    reference = f0+B*(relativeTime/T).^2;
    residual = measured-reference;
    denominator = sum((measured-mean(measured)).^2);

    assert(denominator > eps(max(1,sum(measured.^2))), ...
        'NLFM:Variance', '轨迹频率变化不足，无法计算 R²。');

    R2 = 1-sum(residual.^2)/denominator;

    info = struct;
    info.R2 = R2;
    info.pulse_start_s = origin*T;  % 相对于 sig 第一个样本
    info.time_us = relativeTime*1e6;
    info.measured_GHz = measured/1e9;
    info.reference_GHz = reference/1e9;
    info.rms_error_Hz = sqrt(mean(residual.^2));
    info.time_coverage = min(1, ...
        (max(relativeTime)-min(relativeTime))/T);
    info.frequency_coverage = min(1, ...
        (max(measured)-min(measured))/abs(B));
    info.window_samples = N;
    info.nfft = nfft;
    info.processed_frames = numel(starts);
    info.status = '已计算，未设置验收门限';

    if info.time_coverage < 0.9 || info.frequency_coverage < 0.9
        info.status = '局部轨迹结果，完整脉冲尚未验证';
        warning('NLFM:Partial', '%s', info.status);
    end
end