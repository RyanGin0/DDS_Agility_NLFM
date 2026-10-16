function lut = make_identity_lut(length)
%MAKE_IDENTITY_LUT Identity codeword only; no WP5 arithmetic is implied.
length = require_integer(length, 1, 65536, 'length');
lut = repmat(uint32(hex2dec('FFFF0000')), length, 1);
end
