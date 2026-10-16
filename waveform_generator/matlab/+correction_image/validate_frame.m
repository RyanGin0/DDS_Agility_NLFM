function result = validate_frame(input)
%VALIDATE_FRAME Validate and decode one complete frozen DPD1 request frame.
if isempty(input)
    result = error_result(4, 8, 32, 0);
    return;
end
if ~(isnumeric(input) && isreal(input) && isvector(input))
    result = error_result(4, 8, 32, 0);
    return;
end
raw = double(input(:));
if any(~isfinite(raw)) || any(fix(raw) ~= raw) || any(raw < 0) || any(raw > 255)
    result = error_result(4, 8, 32, 0);
    return;
end
bytes = uint8(raw);
available = numel(bytes);
if available < 32
    result = error_result(4, 8, 32, available);
    return;
end
magic = get_u32le(bytes, 0);
if magic ~= uint32(hex2dec('31445044'))
    result = error_result(1, 0, hex2dec('31445044'), magic);
    return;
end

frame.version_major = bytes(5);
frame.version_minor = bytes(6);
frame.message_type = bytes(7);
frame.flags = bytes(8);
frame.header_bytes = get_u16le(bytes, 8);
frame.reserved0 = get_u16le(bytes, 10);
frame.transaction_id = get_u32le(bytes, 12);
frame.payload_bytes = get_u32le(bytes, 16);
frame.payload_crc32 = get_u32le(bytes, 20);
frame.header_crc32 = get_u32le(bytes, 24);
frame.status_code = get_u32le(bytes, 28);

observedVersion = bitshift(uint32(frame.version_major), 8) + uint32(frame.version_minor);
if frame.version_major ~= 1 || frame.version_minor > 0
    result = error_result(2, 4, hex2dec('0100'), observedVersion, frame);
    return;
end
if ~any(frame.message_type == uint8([1 2 3 hex2dec('10')]))
    result = error_result(3, 6, 0, frame.message_type, frame);
    return;
end
if bitand(frame.flags, uint8(254)) ~= 0
    result = error_result(10, 7, 1, frame.flags, frame);
    return;
end
if frame.reserved0 ~= 0
    result = error_result(10, 10, 0, frame.reserved0, frame);
    return;
end
if frame.status_code ~= 0
    result = error_result(10, 28, 0, frame.status_code, frame);
    return;
end
if frame.transaction_id == 0
    result = error_result(9, 12, 1, 0, frame);
    return;
end
if frame.message_type == hex2dec('10')
    expectedHeader = 128;
else
    expectedHeader = 32;
end
if double(frame.header_bytes) ~= expectedHeader
    result = error_result(4, 8, expectedHeader, frame.header_bytes, frame);
    return;
end
if available < expectedHeader
    result = error_result(4, 8, expectedHeader, available, frame);
    return;
end
if double(frame.payload_bytes) > 524288
    result = error_result(5, 16, 524288, frame.payload_bytes, frame);
    return;
end
if frame.message_type == 1 && frame.payload_bytes ~= 0
    result = error_result(15, 16, 0, frame.payload_bytes, frame);
    return;
end
actualPayloadBytes = available - expectedHeader;
if actualPayloadBytes ~= double(frame.payload_bytes)
    result = error_result(15, 16, frame.payload_bytes, actualPayloadBytes, frame);
    return;
end
actualHeaderCrc = header_crc(bytes(1:expectedHeader));
if actualHeaderCrc ~= frame.header_crc32
    result = error_result(7, 24, frame.header_crc32, actualHeaderCrc, frame);
    return;
end
payload = bytes(expectedHeader + 1:end);
if isempty(payload), actualPayloadCrc = uint32(0); else, actualPayloadCrc = correction_image.crc32(payload); end
if actualPayloadCrc ~= frame.payload_crc32
    result = error_result(8, 20, frame.payload_crc32, actualPayloadCrc, frame);
    return;
end
if frame.message_type ~= hex2dec('10')
    frame.payload = payload;
    result = success_result(frame);
    return;
end

frame.pri_max = get_u32le(bytes, 32);
frame.dpd_enable = get_u32le(bytes, 36);
frame.channel_count = get_u16le(bytes, 40);
frame.lut_entry_bytes = get_u16le(bytes, 42);
frame.lut_format = get_u32le(bytes, 44);
if bitand(frame.dpd_enable, uint32(hex2dec('FFFFFFFE'))) ~= 0
    result = error_result(10, 36, 1, frame.dpd_enable, frame);
    return;
end
if frame.channel_count ~= 2
    result = error_result(11, 40, 2, frame.channel_count, frame);
    return;
end
if frame.lut_entry_bytes ~= 4
    result = error_result(15, 42, 4, frame.lut_entry_bytes, frame);
    return;
end
if frame.lut_format ~= 1
    result = error_result(15, 44, 1, frame.lut_format, frame);
    return;
end
reservedIndex = find(bytes(113:128) ~= 0, 1, 'first');
if ~isempty(reservedIndex)
    result = error_result(10, 111 + reservedIndex, 0, bytes(112 + reservedIndex), frame);
    return;
end
priWords = double(frame.pri_max) + 1;
if priWords > 400000
    result = error_result(12, 32, 400000, priWords, frame);
    return;
end

channels(1) = decode_descriptor(bytes, 48);
channels(2) = decode_descriptor(bytes, 80);
frame.ch0 = channels(1);
frame.ch1 = channels(2);
for index = 1:2
    channel = channels(index);
    base = 48 + (index - 1) * 32;
    if channel.length_words == 0 || double(channel.length_words) > 200000
        result = error_result(12, base + 4, 200000, channel.length_words, frame);
        return;
    end
    if channel.lut_hold_cycles == 0
        result = error_result(13, base + 16, 1, 0, frame);
        return;
    end
    if channel.lut_length == 0 || double(channel.lut_length) > 65536
        result = error_result(14, base + 20, 65536, channel.lut_length, frame);
        return;
    end
    covered = double(channel.lut_length) * double(channel.lut_hold_cycles);
    if covered < double(channel.length_words)
        result = error_result(14, base + 20, channel.length_words, covered, frame);
        return;
    end
    endWord = double(channel.start_word) + double(channel.length_words);
    if endWord > priWords
        result = error_result(12, base, priWords, endWord, frame);
        return;
    end
end
expectedPayload = (double(channels(1).lut_length) + double(channels(2).lut_length)) * 4;
if channels(1).lut_payload_offset ~= 0 || ...
        double(channels(2).lut_payload_offset) ~= double(channels(1).lut_length) * 4 || ...
        expectedPayload ~= actualPayloadBytes
    result = error_result(15, 72, expectedPayload, actualPayloadBytes, frame);
    return;
end
ch0End = double(channels(1).start_word) + double(channels(1).length_words);
ch1End = double(channels(2).start_word) + double(channels(2).length_words);
if double(channels(1).start_word) > double(channels(2).start_word) || ...
        ch0End > double(channels(2).start_word) || ch1End > priWords
    result = error_result(12, 48, channels(2).start_word, ch0End, frame);
    return;
end

for index = 1:2
    byteOffset = double(channels(index).lut_payload_offset);
    byteCount = double(channels(index).lut_length) * 4;
    lutBytes = payload(byteOffset + (1:byteCount));
    actualChannelCrc = correction_image.crc32(lutBytes);
    if actualChannelCrc ~= channels(index).lut_crc32
        result = error_result(16, 76 + (index - 1) * 32, ...
            channels(index).lut_crc32, actualChannelCrc, frame);
        return;
    end
    channels(index).lut_entries = bytes_to_words(lutBytes);
end
frame.ch0 = channels(1);
frame.ch1 = channels(2);
config.transaction_id = frame.transaction_id;
config.pri_max = frame.pri_max;
config.dpd_enable = frame.dpd_enable;
config.lut_format = frame.lut_format;
config.ch0 = config_channel(channels(1));
config.ch1 = config_channel(channels(2));
result = success_result(frame, config);
end

function channel = decode_descriptor(bytes, base)
names = {'start_word','length_words','f_cw','k_cw','lut_hold_cycles', ...
    'lut_length','lut_payload_offset','lut_crc32'};
channel = struct();
for index = 1:numel(names)
    channel.(names{index}) = get_u32le(bytes, base + (index - 1) * 4);
end
end

function words = bytes_to_words(bytes)
count = numel(bytes) / 4;
words = zeros(count, 1, 'uint32');
for index = 1:count
    words(index) = get_u32le(bytes, (index - 1) * 4);
end
end

function output = config_channel(input)
output.start_word = input.start_word;
output.length_words = input.length_words;
output.f_cw = input.f_cw;
output.k_cw = input.k_cw;
output.lut_hold_cycles = input.lut_hold_cycles;
output.lut_length = input.lut_length;
output.lut_entries = input.lut_entries;
end
