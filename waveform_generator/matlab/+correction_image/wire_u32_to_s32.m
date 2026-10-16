function value = wire_u32_to_s32(input)
%WIRE_U32_TO_S32 Interpret a uint32 wire bit pattern as signed int32.
raw = require_integer(input, 0, 4294967295, 'wire_u32');
if raw >= 2147483648
    value = int64(raw - 4294967296);
else
    value = int64(raw);
end
end
