function output = applyPhase(basePhase32, phase16, bypass)
%APPLYPHASE Inject a WP5 phase code into a DDS 32-bit POFF word.
%   output = dac_math.applyPhase(basePhase32, phase16, bypass)
%   basePhase32: full real uint32 array, including empty arrays.
%   phase16: uint16 scalar or array of exactly size(basePhase32).
%   bypass: logical scalar; true preserves basePhase32 bit-for-bit.
%   output: same-shape uint32, (basePhase32 + (phase16 << 16)) mod 2^32.
%   The low 16 bits are unchanged. uint64 addition cannot overflow here;
%   mask before uint32 conversion to avoid MATLAB's saturating cast.
%   All inputs are validated even in bypass. This is numeric injection,
%   not a model of DDS quantization, F/K recurrence, or pipeline timing.
%   Contract: docs/agent_handoffs/WP5_interface.md, section 1.

if ~isa(basePhase32, 'uint32') || ~isreal(basePhase32) || issparse(basePhase32)
    error('dac_math:applyPhase:Base', 'basePhase32 must be a full real uint32 array.');
end
if ~isa(phase16, 'uint16') || ~isreal(phase16) || issparse(phase16)
    error('dac_math:applyPhase:Phase', 'phase16 must be a full real uint16 array.');
end
if ~(isscalar(phase16) || isequal(size(phase16), size(basePhase32)))
    error('dac_math:applyPhase:Shape', 'phase16 must be scalar or exactly size(basePhase32).');
end
if ~islogical(bypass) || ~isscalar(bypass)
    error('dac_math:applyPhase:Bypass', 'bypass must be a logical scalar.');
end
if bypass
    output = basePhase32;
    return
end
wideSum = uint64(basePhase32) + bitshift(uint64(phase16), 16);
output = uint32(bitand(wideSum, uint64(4294967295)));
end
