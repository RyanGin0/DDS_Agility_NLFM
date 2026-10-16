function [s, f, t] = lfmSpectrogram(sig, fs, varargin)
%LFMSPECTROGRAM  Short-time Fourier transform of an LFM signal
%   [S, F, T] = LFMSPECTROGRAM(SIG, FS) computes the spectrogram of the
%   real signal SIG sampled at FS Hz, using a Kaiser window (beta = 10)
%   whose length is MIN(2^13, 2^NEXTPOW2(L/100)) samples, 50% overlap and
%   NFFT = 4*window length. S is the complex STFT matrix (one column per
%   time slice), F the frequency vector (Hz) and T the time vector (s).
%
%   LFMSPECTROGRAM(SIG, FS, 'Name', Value, ...) accepts:
%     'Window'   - window vector. Default kaiser(2^13,10), shortened
%                  automatically for short signals.
%     'NFFT'     - FFT length. Default 4*length(Window).
%     'Noverlap' - overlap in samples. Default length(Window)/2.
%     'FRange'   - [FMIN FMAX] in Hz. Restricts the returned S and F to
%                  this range (like the old 'ylimit' of DRAW_SPECTROGRAM).
%     'CLim'     - color limits in dB for the plot, e.g. [-50 0].
%     'IsPlot'   - logical, draw the spectrogram. Default false.
%     'Figure'   - figure number to draw into. Default: new figure.
%
%   Note: when S is passed on to LFMINBANDSPURIOUS, either omit 'FRange'
%   or make sure it covers the full chirp band, otherwise part of the
%   in-band spurious power is missing.
%
%   See also SPECTROGRAM, LFMINBANDSPURIOUS.
%
%   Copyright (c) 2012 - 2026, LONMP, Tsinghua University,
%   Written by Shangyuan Li,
%
%   Revision Note: Rewritten from draw_spectrogram.m. The old version
%   assigned VARARGOUT in a function that did not declare it.
%   $Version: 2.0 $  $Date: 2026-08-19 $

narginchk(2, 2 + 14);

L = numel(sig);
winlen = min(2^13, 2^nextpow2(max(64, floor(L/100))));

opts = struct('Window', kaiser(winlen, 10), 'NFFT', [], 'Noverlap', [], ...
    'FRange', [], 'CLim', [], 'IsPlot', false, 'Figure', []);

valid = {'Window', 'NFFT', 'Noverlap', 'FRange', 'CLim', 'IsPlot', 'Figure'};
for k = 1:2:numel(varargin)
    idx = find(strcmpi(valid, varargin{k}), 1);
    if isempty(idx)
        error('lfmSpectrogram:unknownOption', ...
            'Unknown option "%s".', varargin{k});
    end
    opts.(valid{idx}) = varargin{k+1};
end

if isempty(opts.NFFT)
    opts.NFFT = 4 * numel(opts.Window);
end
if isempty(opts.Noverlap)
    opts.Noverlap = floor(numel(opts.Window) / 2);
end
if opts.Noverlap >= numel(opts.Window)
    error('lfmSpectrogram:badOverlap', ...
        'Noverlap must be smaller than the window length.');
end

[s, f, t] = spectrogram(sig(:), opts.Window, opts.Noverlap, opts.NFFT, fs);

if ~isempty(opts.FRange)
    fpl = min(opts.FRange);
    fph = max(opts.FRange);
    [~, i1] = min(abs(f - fpl));
    [~, i2] = min(abs(f - fph));
    s = s(i1:i2, :);
    f = f(i1:i2);
end

if opts.IsPlot
    if isempty(opts.Figure)
        figure;
    else
        figure(opts.Figure);
    end
    imagesc(t * 1e6, f / 1e9, 20 * log10(abs(s) / max(abs(s(:)))));
    axis xy;
    colorbar;
    xlabel('Time (\mus)');
    ylabel('Frequency (GHz)');
    if ~isempty(opts.FRange)
        ylim(sort(opts.FRange) / 1e9);
    end
    if ~isempty(opts.CLim)
        caxis(opts.CLim);
    end
    title('LFM Spectrogram');
end

end
