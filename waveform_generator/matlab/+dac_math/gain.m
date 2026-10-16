function output = gain(samples, amp, bypass)
%GAIN Apply the frozen WP5 unsigned Q0.16 gain to signed 16-bit samples.
%   output = dac_math.gain(samples, amp, bypass)
%   samples: full real int16 array, including empty arrays.
%   amp: uint16 scalar or array of exactly size(samples).
%   bypass: logical scalar; true returns samples unchanged.
%   output: int16 array with the same shape as samples.
%
%   Enabled result is floor(double(samples).*double(amp)/65536).
%   All integer products are exactly representable in double (under 2^31),
%   as is division by 2^16. The final cast cannot saturate: the legal result
%   range is [-32768,32766]. No rounding bias or implicit integer overflow.
%   Inputs are validated even in bypass mode. No timing model is implied.
%   Contract: docs/agent_handoffs/WP5_interface.md, section 1.

if ~isa(samples, 'int16') || ~isreal(samples) || issparse(samples)
    error('dac_math:gain:Samples', 'samples must be a full real int16 array.');
end
if ~isa(amp, 'uint16') || ~isreal(amp) || issparse(amp)
    error('dac_math:gain:Amplitude', 'amp must be a full real uint16 array.');
end
if ~(isscalar(amp) || isequal(size(amp), size(samples)))
    error('dac_math:gain:Shape', 'amp must be scalar or exactly size(samples).');
end
if ~islogical(bypass) || ~isscalar(bypass)
    error('dac_math:gain:Bypass', 'bypass must be a logical scalar.');
end
if bypass
    output = samples;
    return
end
product = double(samples) .* double(amp);
output = int16(floor(product ./ 65536));
end
