function frame = pack_dpd_image(input)
%PACK_DPD_IMAGE Pack a complete 128-byte DPD_UPDATE plus payload.
config = correction_image.validate_config(input);
lut0 = words_to_bytes(config.ch0.lut_entries);
lut1 = words_to_bytes(config.ch1.lut_entries);
payload = [lut0; lut1];
header = zeros(128, 1, 'uint8');
header(1:4) = uint8('DPD1');
header(5:8) = uint8([1 0 hex2dec('10') 1]);
header = put_u16le(header, 8, uint16(128));
header = put_u32le(header, 12, config.transaction_id);
header = put_u32le(header, 16, uint32(numel(payload)));
header = put_u32le(header, 20, correction_image.crc32(payload));
header = put_u32le(header, 28, uint32(0));
header = put_u32le(header, 32, config.pri_max);
header = put_u32le(header, 36, config.dpd_enable);
header = put_u16le(header, 40, uint16(2));
header = put_u16le(header, 42, uint16(4));
header = put_u32le(header, 44, uint32(1));
header = put_descriptor(header, 48, config.ch0, 0, correction_image.crc32(lut0));
header = put_descriptor(header, 80, config.ch1, numel(lut0), correction_image.crc32(lut1));
header = put_u32le(header, 24, uint32(0));
header = put_u32le(header, 24, header_crc(header));
frame = [header; payload];
end

function header = put_descriptor(header, base, channel, payloadOffset, crc)
fields = uint32([channel.start_word; channel.length_words; channel.f_cw; ...
    channel.k_cw; channel.lut_hold_cycles; channel.lut_length; ...
    uint32(payloadOffset); crc]);
for index = 1:8
    header = put_u32le(header, base + (index - 1) * 4, fields(index));
end
end
