function crc = header_crc(header)
%HEADER_CRC CRC-32/ISO-HDLC with bytes 24..27 treated as zero.
bytes = uint8(header(:));
bytes(25:28) = 0;
crc = correction_image.crc32(bytes);
end
