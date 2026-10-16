function crc = crc32(bytes)
%CRC32 Independent CRC-32/ISO-HDLC over on-wire bytes.
bytes = uint8(bytes(:));
crc = uint32(hex2dec('FFFFFFFF'));
poly = uint32(hex2dec('EDB88320'));
for index = 1:numel(bytes)
    crc = bitxor(crc, uint32(bytes(index)));
    for bitIndex = 1:8
        if bitand(crc, uint32(1)) ~= 0
            crc = bitxor(bitshift(crc, -1), poly);
        else
            crc = bitshift(crc, -1);
        end
    end
end
crc = bitcmp(crc, 'uint32');
end
