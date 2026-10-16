function value = s32_to_wire_u32(input)
%S32_TO_WIRE_U32 Encode a signed int32 value as its uint32 wire pattern.
signed = require_integer(input, -2147483648, 2147483647, 'signed_int32');
if signed < 0, signed = signed + 4294967296; end
value = uint32(signed);
end
