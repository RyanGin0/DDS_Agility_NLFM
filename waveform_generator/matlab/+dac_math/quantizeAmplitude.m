function code = quantizeAmplitude(amplitude)
%QUANTIZEAMPLITUDE Compile normalized amplitude to WP5 unsigned Q0.16.
%   code = dac_math.quantizeAmplitude(amplitude)
%   amplitude: full real finite single/double array, every value in [0,1].
%   code: same-shape uint16, min(65535,floor(amplitude*65536+0.5)).
%   Half steps round upward. The unity endpoint (and its nearest-code
%   rounding bin) maps to 65535, representing 65535/65536, not exactly 1.
%   Out-of-domain inputs are rejected, never silently clipped into range.
%   Contract: docs/agent_handoffs/WP5_interface.md, section 1.

if ~isfloat(amplitude) || ~isreal(amplitude) || issparse(amplitude) || ...
        any(~isfinite(amplitude(:))) || any(amplitude(:) < 0 | amplitude(:) > 1)
    error('dac_math:quantizeAmplitude:Input', 'amplitude must be a full finite real floating-point array in [0,1].');
end
rounded = floor(double(amplitude) .* 65536 + 0.5);
code = uint16(min(65535, rounded));
end
