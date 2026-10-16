function bytes = put_u16le(bytes, offset, value)
%PUT_U16LE Write a zero-based little-endian uint16.
value = uint16(value);
bytes(offset + (1:2)) = uint8([bitand(value, uint16(255)); ...
                               bitand(bitshift(value, -8), uint16(255))]);
end
