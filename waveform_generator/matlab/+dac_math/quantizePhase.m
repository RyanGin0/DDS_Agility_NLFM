function code = quantizePhase(theta)
%QUANTIZEPHASE Compile finite real radians to wrapped WP5 phase_u16.
%   code = dac_math.quantizePhase(theta)
%   theta: full real single/double array in radians; shape is preserved.
%   code: uint16, nearest phase step with half steps rounded upward after
%   wrapping turns into [0,1). A rounded 65536 wraps to 0 BEFORE casting.
%   Negative angles and multiple turns are legal; NaN/Inf are rejected.
%   Precision for very large angles is limited by the floating input.
%   Contract: docs/agent_handoffs/WP5_interface.md, section 1.

if ~isfloat(theta) || ~isreal(theta) || issparse(theta) || any(~isfinite(theta(:)))
    error('dac_math:quantizePhase:Input', 'theta must be a full finite real floating-point array in radians.');
end
turns = mod(double(theta) ./ (2*pi), 1);
wrapped = mod(floor(turns .* 65536 + 0.5), 65536);
code = uint16(wrapped);
end
