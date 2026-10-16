function value = get_u16le(bytes, offset)
%GET_U16LE Read a zero-based little-endian uint16.
value = bitor(uint16(bytes(offset + 1)), ...
              bitshift(uint16(bytes(offset + 2)), 8));
end
