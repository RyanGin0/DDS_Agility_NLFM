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
