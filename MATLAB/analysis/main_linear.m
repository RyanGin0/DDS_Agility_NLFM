% 运行前核对下方 fs、f0、f1、tau 及 data_file，单位为 Hz 和秒。
% 依赖 MATLAB Signal Processing Toolbox。

close all; clearvars; clc;

%% 0. 测试信号: 理想 LFM + 已知纹波 + 带内单音
fs = 40e9; f0 = 6.5e9; f1 = 11.5e9; tau = 100e-6; BW = f1 - f0;
t = (0:round(tau*fs)-1)'/fs;
df = 1e6;                            % 纹波 -> 理论线性度 df/|BW|

data_file = 'C:/Users/RyanGin/Desktop/DDS_MATLAB_Release_1109/app/data/sessions/LFM_new/raw_scope.mat';
load(data_file, 'capture');

sig = capture.channels{1,1}.voltage_v;

%% 线性度
lin1 = lfmLinearityPhaseDiff(sig, fs, f0, BW, tau, 'Interval', 5000);
%lin2 = lfmLinearityDechirpSweep(sig, fs, BW, tau, 1e-9, 100e-9, 2e-9);
lin3 = lfmLinearitySTFT(sig, fs, f0, BW, tau);
%fprintf('[三方法] 相位差分=%.4g, 去斜=%.4g, 谱峰=%.4g \n', lin1, lin2, lin3);
fprintf('相位差分=%.4g, 谱峰=%.4g \n', lin1, lin3);

%% 相关函数
function [linearity, f_error, t] = lfmLinearityPhaseDiff(sig, fs, f0, BW, tau, varargin)
%LFMLINEARITYPHASEDIFF  FM linearity by the phase-difference method
%   LINEARITY = LFMLINEARITYPHASEDIFF(SIG, FS, F0, BW, TAU) computes the FM
%   linearity of the LFM signal SIG (sampled at FS Hz, sweeping from F0 to
%   F0 + BW over TAU seconds) as
%
%       LINEARITY = MAX(|F_ERROR|) / |BW|
%
%   where F_ERROR is the residual between the measured instantaneous
%   frequency (Hilbert transform + phase differentiation, LFMINSTFREQ) and
%   a reference straight line.
%
%   LFMLINEARITYPHASEDIFF(..., 'Name', Value, ...) accepts:
%     'Interval'     - phase-difference interval in samples, default 1.
%     'EdgeFraction' - fraction of the points trimmed at both ends against
%                      Hilbert/unwrap edge effects, default 0.01.
%     'RefLine'      - reference of the residual:
%                        'fit'   (default) least-squares line through the
%                                 measured IF. Slope and offset errors are
%                                 excluded; only the nonlinearity counts.
%                        'ideal' nominal chirp F0 + BW/TAU*T.
%     'Delay'        - start time of the chirp inside the record, in seconds
%                      (default 0). Only used by 'ideal': F0 + BW/TAU*(T-Delay).
%                      Estimate it with LFMESTIMATEDELAY for measured records;
%                      an uncompensated delay D gives a constant F_E = K*D.
%     'Extract'      - logical, default false. For measured records with
%                      idle (zero) padding: locate the burst and align it
%                      (LFMPREPARESIGNAL). The residual fractional delay
%                      is applied automatically ('Delay' ignored then).
%     'IsPlot'       - logical, draw the IF and the residual. Default
%                      false.
%
%   [LINEARITY, F_ERROR, T] = ... also returns the residual (Hz) and its
%   time vector (s).
%
%   The old Cal_LFM_FMlinearity1 compared only the fitted straight line
%   with the ideal line, so a pure frequency ripple with the correct
%   average slope yielded ~0; the residual definition above fixes this.
%
%   See also LFMINSTFREQ, LFMLINEARITYDECHIRP, LFMLINEARITYSTFT.
%
%   Copyright (c) 2012 - 2026, LONMP, Tsinghua University,
%   Written by Shangyuan Li,
%
%   Revision Note: Rewritten from Cal_LFM_FMlinearity1.m
%   $Version: 2.0 $  $Date: 2026-08-19 $

narginchk(5, 5 + 10);

interval = 1;
edge = 0.01;
refline = 'fit';
delay = 0;
extract = false;
isplot = false;
valid = {'Interval', 'EdgeFraction', 'RefLine', 'Delay', 'Extract', 'IsPlot'};
for k = 1:2:numel(varargin)
    idx = find(strcmpi(valid, varargin{k}), 1);
    if isempty(idx)
        error('lfmLinearityPhaseDiff:unknownOption', ...
            'Unknown option "%s".', varargin{k});
    end
    switch valid{idx}
        case 'Interval',     interval = varargin{k+1};
        case 'EdgeFraction', edge = varargin{k+1};
        case 'RefLine',      refline = varargin{k+1};
        case 'Delay',        delay = varargin{k+1};
        case 'Extract',      extract = varargin{k+1};
        case 'IsPlot',       isplot = varargin{k+1};
    end
end
validateattributes(interval, {'numeric'}, ...
    {'scalar', 'integer', 'positive'}, 'lfmLinearityPhaseDiff', 'Interval');
validateattributes(edge, {'numeric'}, ...
    {'scalar', 'nonnegative', '<', 0.5}, 'lfmLinearityPhaseDiff', 'EdgeFraction');

if extract
    [sig, ~, pinfo] = lfmPrepareSignal(sig, fs, f0, f0 + BW, tau);
    delay = pinfo.LocalDelayTime;
end

[f_inst, t] = lfmInstFreq(sig, fs, 'Interval', interval);

% Trim both ends: the Hilbert transform and the unwrap are not reliable
% near the boundaries of a finite record.
n = numel(f_inst);
i1 = floor(n * edge) + 1;
i2 = n - floor(n * edge);
t = t(i1:i2);
f_inst = f_inst(i1:i2);

switch lower(refline)
    case 'fit'
        p = polyfit(t, f_inst, 1);
        f_ref = polyval(p, t);
    case 'ideal'
        f_ref = f0 + (BW / tau) * (t - delay);   % delay = chirp 起点在记录中的时刻(s)
    otherwise
        error('lfmLinearityPhaseDiff:badRefLine', ...
            'RefLine must be ''fit'' or ''ideal''.');
end

f_error = f_inst - f_ref;
linearity = max(abs(f_error)) / abs(BW);

if isplot
    figure;
    subplot(2, 1, 1);
    plot(t * 1e6, f_inst / 1e9, '.', 'MarkerSize', 4);
    hold on;
    plot(t * 1e6, f_ref / 1e9, 'r');
    hold off;
    xlabel('Time (\mus)');
    ylabel('Frequency (GHz)');
    legend('Measured IF', 'Reference line');
    title('Phase-difference method');
    subplot(2, 1, 2);
    plot(t * 1e6, f_error / abs(BW));
    xlabel('Time (\mus)');
    ylabel('F_{error} / |BW|');
    grid on;
end

end


function [linearity, f_error, t] = lfmLinearitySTFT(sig, fs, f0, BW, tau, varargin)
%LFMLINEARITYSTFT  FM linearity by spectrogram peak detection
%   LINEARITY = LFMLINEARITYSTFT(SIG, FS, F0, BW, TAU) segments SIG with a
%   Kaiser window, finds the spectral peak of every time slice and refines
%   it to sub-bin accuracy by parabolic interpolation of the dB magnitude,
%   then computes LINEARITY = MAX(|F_ERROR|)/|BW| from the residual
%   between the detected frequency track and a reference straight line
%   (see LFMLINEARITYPHASEDIFF for the 'RefLine' semantics).
%
%   The peak frequency is read from the frequency vector returned by
%   SPECTROGRAM itself, which fixes the one-bin offset of
%   Cal_LFM_FMlinearity3 (which used I*FS/NFFT instead of F(I)), and the
%   sub-bin interpolation removes the FS/NFFT quantization floor.
%
%   Name/value options:
%     'Window'      - window vector. Default kaiser(2^nextpow2(L/500),6).
%     'NFFT'        - FFT length. Default 2^nextpow2(L/100).
%     'Noverlap'    - overlap in samples. Default length(Window)/2.
%     'EdgeFraction'- fraction of the time slices trimmed at both ends,
%                     default 0.05.
%     'RefLine'     - 'fit' (default) or 'ideal'.
%     'Delay'       - chirp start time in the record (s), default 0. Used
%                     by 'ideal': F0 + BW/TAU*(T-Delay).
%     'Extract'     - logical, default false. For measured records with
%                     idle (zero) padding: locate the burst and align it
%                     (LFMPREPARESIGNAL); the residual fractional delay is
%                     applied automatically ('Delay' ignored then).
%     'IsPlot'      - logical, default false.
%
%   [LINEARITY, F_ERROR, T] = ... also returns the residual (Hz) and the
%   time vector of the retained slices (s).
%
%   See also SPECTROGRAM, LFMLINEARITYPHASEDIFF, LFMSPECTROGRAM.
%
%   Copyright (c) 2012 - 2026, LONMP, Tsinghua University,
%   Written by Shangyuan Li,
%
%   Revision Note: Rewritten from Cal_LFM_FMlinearity3.m
%   $Version: 2.0 $  $Date: 2026-08-19 $

narginchk(5, 5 + 12);

L = numel(sig);
opts = struct('Window', [], 'NFFT', [], 'Noverlap', [], ...
    'EdgeFraction', 0.05, 'RefLine', 'fit', 'Delay', 0, ...
    'Extract', false, 'IsPlot', false);
valid = fieldnames(opts);
for k = 1:2:numel(varargin)
    idx = find(strcmpi(valid, varargin{k}), 1);
    if isempty(idx)
        error('lfmLinearitySTFT:unknownOption', ...
            'Unknown option "%s".', varargin{k});
    end
    opts.(valid{idx}) = varargin{k+1};
end

if opts.Extract
    [sig, ~, pinfo] = lfmPrepareSignal(sig, fs, f0, f0 + BW, tau);
    opts.Delay = pinfo.LocalDelayTime;
    L = numel(sig);                           % 截取后长度
end

if isempty(opts.Window)
    opts.Window = kaiser(2^nextpow2(max(64, floor(L/500))), 6);
end
if isempty(opts.NFFT)
    opts.NFFT = 2^nextpow2(max(64, floor(L/100)));
end
if isempty(opts.Noverlap)
    opts.Noverlap = floor(numel(opts.Window) / 2);
end

[s, f, t] = spectrogram(sig(:), opts.Window, opts.Noverlap, opts.NFFT, fs);
df = f(2) - f(1);
nf = numel(f);

% Peak detection + parabolic refinement on the dB magnitude
ncol = size(s, 2);
f_track = zeros(ncol, 1);
for i = 1:ncol
    [mag, idx] = max(abs(s(:, i)));
    delta = 0;
    if idx > 1 && idx < nf
        lmag = 20*log10(abs(s(idx-1, i)));
        rmag = 20*log10(abs(s(idx+1, i)));
        cmag = 20*log10(mag);
        den = lmag - 2*cmag + rmag;
        if den < 0                            % concave, interpolation valid
            delta = max(-0.5, min(0.5, 0.5*(lmag - rmag)/den));
        end
    end
    f_track(i) = f(idx) + delta * df;
end

% Trim the edge slices, where the window straddles the burst boundary
i1 = floor(ncol * opts.EdgeFraction) + 1;
i2 = ncol - floor(ncol * opts.EdgeFraction);
t = t(i1:i2);
t = t(:);                % SPECTROGRAM may return a row vector
f_track = f_track(i1:i2);

switch lower(opts.RefLine)
    case 'fit'
        p = polyfit(t, f_track, 1);
        f_ref = polyval(p, t);
    case 'ideal'
        f_ref = f0 + (BW / tau) * (t - opts.Delay);  % Delay = chirp 起点时刻(s)
    otherwise
        error('lfmLinearitySTFT:badRefLine', ...
            'RefLine must be ''fit'' or ''ideal''.');
end

f_error = f_track - f_ref;
linearity = max(abs(f_error)) / abs(BW);

if opts.IsPlot
    figure;
    subplot(2, 1, 1);
    plot(t * 1e6, f_track / 1e9, '.', 'MarkerSize', 8);
    hold on;
    plot(t * 1e6, f_ref / 1e9, 'r');
    hold off;
    xlabel('Time (\mus)');
    ylabel('Frequency (GHz)');
    legend('STFT peak track', 'Reference line');
    title('Spectrogram peak-detection method');
    subplot(2, 1, 2);
    plot(t * 1e6, f_error / abs(BW));
    xlabel('Time (\mus)');
    ylabel('F_{error} / |BW|');
    grid on;
end

end


function [f_inst, t] = lfmInstFreq(sig, fs, varargin)
%LFMINSTFREQ  Instantaneous frequency from the Hilbert analytic signal
%   [F_INST, T] = LFMINSTFREQ(SIG, FS) returns the instantaneous frequency
%   F_INST (Hz) of the real signal SIG sampled at FS Hz, obtained by
%   differentiating the unwrapped phase of the analytic signal, together
%   with the time vector T (s) of the interval midpoints. SIG may be a row
%   or a column vector; F_INST and T are column vectors whose length is
%   NUMEL(SIG)-1 (or less when 'Interval' is used).
%
%   LFMINSTFREQ(SIG, FS, 'Interval', N) differentiates the unwrapped phase
%   every N samples instead of every sample. Larger N averages down noise
%   at the cost of a group-delay smoothing of N/(2*FS) seconds. The mean of
%   SIG is removed before the Hilbert transform so that a DC offset does
%   not disturb the phase near the band edges.
%
%   See also HILBERT, UNWRAP, LFMLINEARITYPHASEDIFF.
%
%   Copyright (c) 2012 - 2026, LONMP, Tsinghua University,
%   Written by Shangyuan Li,
%
%   Revision Note: Factored out of Cal_LFM_FMlinearity1.m
%   $Version: 1.0 $  $Date: 2026-08-19 $

narginchk(2, 4);

interval = 1;
for k = 1:2:numel(varargin)
    if strcmpi(varargin{k}, 'Interval')
        interval = varargin{k+1};
    else
        error('lfmInstFreq:unknownOption', ...
            'Unknown option "%s".', varargin{k});
    end
end
validateattributes(interval, {'numeric'}, ...
    {'scalar', 'integer', 'positive'}, 'lfmInstFreq', 'Interval');

sig = sig(:);
sig = sig - mean(sig);
interval = min(interval, numel(sig) - 1);

phi = unwrap(angle(hilbert(sig)));

% Difference of the unwrapped phase over 'interval' samples, converted to
% Hz. The m-th element uses samples m and m+interval, so its time is the
% midpoint (m - 1 + interval/2)/FS.
f_inst = (phi(1+interval:end) - phi(1:end-interval)) ...
    * fs / (2*pi*interval);
t = ((0:numel(f_inst)-1)' + interval/2) / fs;

end


function [seg, est, info] = lfmPrepareSignal(sig, fs, f0, f1, tau, varargin)
%LFMPREPARESIGNAL  Prepare a measured LFM record for the analysis functions
%   [SEG, EST, INFO] = LFMPREPARESIGNAL(SIG, FS, F0, F1, TAU) preprocesses
%   an experimentally acquired LFM record:
%
%     1) burst extraction - records are often surrounded by idle (zero)
%        samples (like the trailing zeros LINEARFM can add); the burst is
%        located from the envelope with LFMEXTRACTSEGMENT;
%     2) alignment - the fractional-sample start delay, initial phase and
%        amplitude are estimated with LFMESTIMATEDELAY (correlation coarse
%        + FFT tone refinement), and the record is cropped by the INTEGER
%        part of the delay so that only a sub-sample residual remains.
%
%   SEG is the aligned chirp segment (exactly ROUND(TAU*FS) samples),
%   suitable for every lfm* analysis function together with the residual
%   delay INFO.LocalDelay (seconds). EST is the LFMESTIMATEDELAY struct on
%   the ORIGINAL record (Delay/DelayTime/Phase0/Amplitude/CorrPeak).
%
%   Name/value options:
%     'Extract' - logical, extract the burst first. Default [] = auto
%                 (extract when the record is longer than TAU*FS by more
%                 than 1%). Set false for already-trimmed records.
%     'Align'   - logical, estimate the delay and integer-crop. Default
%                 true. Set false to only extract.
%
%   INFO fields: .Offset (samples trimmed from the record head by
%   extraction), .LocalDelay (delay of the chirp start inside SEG, in
%   samples and seconds - fractional only), .Extracted, .Aligned.
%
%   See also LFMEXTRACTSEGMENT, LFMESTIMATEDELAY, LFMLINEARITYMEASURED,
%   LFMPHASEERROR, LFMPULSECOMPRESSDECHIRP.
%
%   Copyright (c) 2026, LONMP, Tsinghua University,
%   Written by Shangyuan Li,
%
%   Revision Note: Shared preprocessing for measured records (zero
%   padding + fractional delay + initial phase), used by the analysis
%   functions via their 'Align'/'Extract' options.
%   $Version: 1.0 $  $Date: 2026-08-21 $

narginchk(5, 5 + 4);

extract = [];
align = true;
for k = 1:2:numel(varargin)
    switch lower(varargin{k})
        case 'extract', extract = varargin{k+1};
        case 'align',   align = varargin{k+1};
        otherwise
            error('lfmPrepareSignal:unknownOption', ...
                'Unknown option "%s".', varargin{k});
    end
end

x = sig(:);
nChirp = round(tau * fs);

% ---- 1) 截取脉冲(默认自动: 记录比chirp长1%以上即截取) ----
offset = 0;
extracted = false;
if isempty(extract)
    extract = numel(x) > nChirp * 1.01;
end
if extract
    if numel(x) < nChirp
        error('lfmPrepareSignal:tooShort', ...
            'Record (%d samples) is shorter than the chirp (%d samples).', ...
            numel(x), nChirp);
    end
    [seg0, rg] = lfmExtractSegment(x, fs, tau);
    offset = rg(1) - 1;
    extracted = true;
else
    seg0 = x;
end

% ---- 2) 对齐估计 + 整数裁剪(只留分数残差) ----
est = lfmEstimateDelay(seg0, fs, f0, f1, tau);
delayTotal = est.Delay;                       % 原记录坐标

localDelay = est.Delay;
if align
    i0 = max(1, min(numel(seg0) - nChirp + 1, round(est.Delay) + 1));
    seg0 = seg0(i0 : i0 + nChirp - 1);
    localDelay = est.Delay - (i0 - 1);
end

seg = seg0;
est.Delay = delayTotal + offset;              % 折算回原记录坐标
est.DelayTime = est.Delay / fs;

info = struct('Offset', offset, 'Extracted', extracted, ...
    'Aligned', align, 'LocalDelay', localDelay, ...
    'LocalDelayTime', localDelay / fs);

end


function [seg, range] = lfmExtractSegment(sig, fs, tau, varargin)
%LFMEXTRACTSEGMENT  Extract the LFM burst from an acquisition record
%   [SEG, RANGE] = LFMEXTRACTSEGMENT(SIG, FS, TAU) locates the signal burst
%   inside the acquired record SIG (surrounded by idle samples) and returns
%   exactly ROUND(TAU*FS) samples centered on the detected burst, together
%   with RANGE = [FIRST LAST], the indices taken from SIG. SIG may be a row
%   or a column vector; SEG keeps its orientation.
%
%   The burst is detected from the envelope ABS(HILBERT(SIG)) crossing a
%   threshold; the longest run above the threshold is taken as the burst,
%   so leading/trailing transients and isolated spikes are rejected. This
%   replaces FIND_VALID_VALUE, which scanned outward from the middle of the
%   record and relied on the idle samples being exactly zero.
%
%   LFMINSTFREQ(..., 'Name', Value, ...) accepts:
%     'Threshold' - envelope threshold, relative to the peak envelope.
%                  Default 0.05.
%     'IsPlot'    - logical, draw the envelope and the extracted range.
%                  Default false.
%
%   See also HILBERT, LINEARFM.
%
%   Copyright (c) 2012 - 2026, LONMP, Tsinghua University,
%   Written by Shangyuan Li,
%
%   Revision Note: Rewritten from find_valid_value.m
%   $Version: 2.0 $  $Date: 2026-08-19 $

narginchk(3, 3 + 4);

threshold = 0.05;
isplot = false;
valid = {'Threshold', 'IsPlot'};
for k = 1:2:numel(varargin)
    idx = find(strcmpi(valid, varargin{k}), 1);
    if isempty(idx)
        error('lfmExtractSegment:unknownOption', ...
            'Unknown option "%s".', varargin{k});
    end
    switch valid{idx}
        case 'Threshold', threshold = varargin{k+1};
        case 'IsPlot',    isplot = varargin{k+1};
    end
end
validateattributes(threshold, {'numeric'}, ...
    {'scalar', 'positive', '<', 1}, 'lfmExtractSegment', 'Threshold');

x = sig(:);
env = abs(hilbert(x - mean(x)));
env = env / max(env);

above = env > threshold;
edge = diff([false; above; false]);
run_start = find(edge == 1);
run_stop = find(edge == -1) - 1;
if isempty(run_start)
    error('lfmExtractSegment:noSignal', ...
        'No sample above the envelope threshold %.3g.', threshold);
end

% Longest run above threshold = the chirp burst
[~, im] = max(run_stop - run_start);

N = round(tau * fs);
N = min(N, numel(x));
center = floor((run_start(im) + run_stop(im)) / 2);
first = center - floor(N / 2) + 1;
first = max(1, min(numel(x) - N + 1, first));

range = [first, first + N - 1];
seg = sig(range(1):range(2));

if isplot
    figure;
    plot((0:numel(x)-1)' / fs * 1e6, env);
    hold on;
    plot(range(1:2) / fs * 1e6, [1 1] * threshold, 'r--');
    xline(range(1) / fs * 1e6, 'k--');
    xline(range(2) / fs * 1e6, 'k--');
    hold off;
    xlabel('Time (\mus)');
    ylabel('Normalized envelope');
    title('Extracted LFM segment');
end

end


function est = lfmEstimateDelay(sig, fs, f0, f1, tau, varargin)
%LFMESTIMATEDELAY  Estimate the start delay, initial phase and amplitude of a
%   measured LFM burst relative to the nominal chirp.
%   EST = LFMESTIMATEDELAY(SIG, FS, F0, F1, TAU) returns a struct EST with
%
%     EST.Delay      - chirp start time inside the record (samples, fractional)
%     EST.DelayTime  - same in seconds
%     EST.Phase0     - initial phase (rad)
%     EST.Amplitude  - burst amplitude (from the analytic envelope mean)
%     EST.CorrPeak   - normalized correlation peak (alignment quality)
%
%   Algorithm:
%     1) coarse: cross-correlation of the analytic SIG with the nominal
%        chirp (equivalent to pulse compression), quadratic interpolation
%        of the peak. Accuracy ~ 1/BW.
%     2) refinement: demodulate with the currently aligned reference; a
%        residual delay eps shows up as a tone at frequency -K*eps
%        (K = BW/TAU), estimated from the FFT peak (parabolic
%        interpolation) and polished with a phase-slope fit. Exact to
%        sub-picosecond for clean signals.
%
%   Limitation: for waveforms with a large modulation-index ripple
%   (df/fm >> 1) the FFT refinement may lock onto a ripple sideband,
%   leaving a delay error of tens of samples. That error biases the
%   'ideal' reference by |K|*D/fs/|BW|, typically far below the
%   linearity caused by the ripple itself, and is therefore harmless;
%   the reported Phase0 is taken from the first 2% of the burst where
%   the ripple phase is still ~0.
%
%   SIG may contain idle samples before/after the burst. The mean is
%   removed internally. Name/value options:
%     'IsPlot' - draw the compressed correlation and the aligned
%                demodulated phase. Default false.
%
%   See also LFMLINEARITYMEASURED, LFMLINEARITYPHASEDIFF.
%
%   Copyright (c) 2026, LONMP, Tsinghua University,
%   Written by Shangyuan Li,
%
%   Revision Note: New function for measured (unaligned) waveforms
%   $Version: 1.0 $  $Date: 2026-08-20 $

narginchk(5, 5 + 2);

isplot = false;
for k = 1:2:numel(varargin)
    if strcmpi(varargin{k}, 'IsPlot')
        isplot = varargin{k+1};
    else
        error('lfmEstimateDelay:unknownOption', ...
            'Unknown option "%s".', varargin{k});
    end
end

x = sig(:);
x = x - mean(x);
N = numel(x);
t = (0:N-1)' / fs;
K = (f1 - f0) / tau;

% ---- 1) 粗对齐: 解析互相关(脉冲压缩) + 抛物线插值 ----
a = hilbert(x);
aref = exp(1i*2*pi*(f0*t + 0.5*K*t.^2));
nfft = 2^nextpow2(2*N);
xc = ifft(fft(a, nfft) .* conj(fft(aref, nfft)));
[correlationPeak, pk] = max(abs(xc(1:N)));
d = pk - 1;                                  % 0-based lag = 前导空闲样点数
if pk > 1 && pk < N
    ym = abs(xc(pk-1)); y0 = abs(xc(pk)); yp = abs(xc(pk+1));
    den = ym - 2*y0 + yp;
    if den < 0
        d = d + max(-0.5, min(0.5, 0.5*(ym - yp)/den));
    end
end
coarse = d;

% ---- 2) 精化: FFT 频谱峰估计残余频偏 -> 残余延迟 ----
% 对齐解调后, 残余延迟 eps 表现为频率 -K*eps 的单音; 用 FFT 峰(抛物线
% 插值)估计. 相比相位解卷绕斜率法, 容限从 fs/(2|K|) 个样点(可能仅数百)
% 扩大到 fs/(2|K|)*N/2 量级, 对粗对齐的大误差(如大调制指数纹波造成的
% 相关脊状模糊)稳健.
for it = 1:2
    u = t - d/fs;
    m = u >= 0 & u <= tau;
    th = 2*pi*(f0*u(m) + 0.5*K*u(m).^2);
    z = a(m) .* exp(-1i*th);
    nz = numel(z);
    Z = fft(z .* hann(nz));
    [~, pk] = max(abs(Z(1:floor(nz/2))));
    delta = 0;
    if (pk > 1) && (pk < floor(nz/2))
        ym = abs(Z(pk-1)); y0 = abs(Z(pk)); yp = abs(Z(pk+1));
        den = ym - 2*y0 + yp;
        if den < 0, delta = 0.5*(ym - yp)/den; end
    end
    f_off = (pk - 1 + delta) * fs / nz;
    d = d - (f_off / K) * fs;               % eps = -f_off/K (秒)
end
% 最终相位斜率抛光(此时残余远小于解卷绕混叠容限)
u = t - d/fs;
m = u >= 0 & u <= tau;
th = 2*pi*(f0*u(m) + 0.5*K*u(m).^2);
phi = unwrap(angle(a(m) .* exp(-1i*th)));
p = polyfit(u(m), phi, 1);
d = d - (p(1) / (2*pi*K)) * fs;

% ---- 3) 初相与幅度 ----
% 初相取脉冲起始 2% 段的均值: 该段纹波相位近似为零, 避免大调制指数
% 纹波的平均相位混入(整段均值会叠加纹波平均相位, 模 2*pi)
u = t - d/fs;
m = u >= 0 & u <= tau;
th = 2*pi*(f0*u(m) + 0.5*K*u(m).^2);
z = a(m) .* exp(-1i*th);
m0 = u >= 0 & u <= max(min(0.02*tau, tau), 1/fs);
th0 = 2*pi*(f0*u(m0) + 0.5*K*u(m0).^2);
est.Phase0 = angle(sum(a(m0) .* exp(-1i*th0)));
est.Amplitude = mean(abs(z));
est.Delay = d;
est.DelayTime = d / fs;
est.CorrPeak = correlationPeak / sum(m);
est.CoarseDelay = coarse;

if isplot
    figure;
    subplot(2,1,1);
    plot((0:N-1)/fs*1e6, abs(xc(1:N)));
    hold on;
    xline(d/fs*1e6, 'r--');
    hold off;
    xlabel('Lag (\mus)'); ylabel('|correlation|');
    title(sprintf('脉冲压缩粗对齐: 峰 @ %.4f 样点, 精化后 %.4f', coarse, d));
    grid on;
    subplot(2,1,2);
    plot(u(m)*1e6, unwrap(angle(z)));
    xlabel('对齐后chirp时间基 (\mus)'); ylabel('解调相位 (rad)');
    title(sprintf('对齐后解调相位(斜率已消除), 初相 \\phi_0 = %.4f rad', est.Phase0));
    grid on;
end

end
