function mutations = make_error_mutations(validFrame)
%MAKE_ERROR_MUTATIONS Deterministic single-purpose mutations of a legal image.
base = uint8(validFrame(:));
checked = correction_image.unpack_dpd_image(base);
if ~checked.ok
    error('WP8A:Validation', 'base mutation frame must be a legal DPD_UPDATE');
end
ch0 = checked.frame.ch0;
ch1 = checked.frame.ch1;
priWords = double(checked.frame.pri_max) + 1;

badPayload = base;
badPayload(end) = bitxor(badPayload(end), uint8(1));
duplicate = base;
duplicate(129) = bitxor(duplicate(129), uint8(1));
payload = duplicate(129:end);
duplicate = put_u32le(duplicate, 20, correction_image.crc32(payload));
ch0Bytes = payload(1:double(ch0.lut_length) * 4);
duplicate = put_u32le(duplicate, 76, correction_image.crc32(ch0Bytes));
duplicate(1:128) = finalize_header(duplicate(1:128));

mutations.empty_header = single_mutation(zeros(0, 1, 'uint8'), 4, 'truncate to zero bytes');
mutations.short_header = single_mutation(base(1:31), 4, 'truncate to 31 bytes');
mutations.bad_magic = single_mutation(mutate_u8(base, 0, bitxor(base(1), uint8(1)), false), 1, 'flip magic byte 0');
mutations.bad_version = single_mutation(mutate_u8(base, 4, 2, true), 2, 'set version_major=2');
mutations.bad_header_bytes = single_mutation(mutate_u16(base, 8, 127, true), 4, 'set header_bytes=127');
mutations.bad_header_crc = single_mutation(mutate_u32(base, 24, bitxor(get_u32le(base, 24), uint32(1)), false), 7, 'flip stored header CRC');
mutations.bad_payload_crc = single_mutation(badPayload, 8, 'flip final payload byte with stale CRCs');
mutations.oversize = single_mutation(mutate_u32(base, 16, 524289, true), 5, 'declare payload one byte too large');
mutations.txid_zero = single_mutation(mutate_u32(base, 12, 0, true), 9, 'set transaction_id=0');
mutations.reserved_nonzero = single_mutation(mutate_u8(base, 112, 1, true), 10, 'set reserved1 byte 112');
mutations.bad_channel_count = single_mutation(mutate_u16(base, 40, 1, true), 11, 'set channel_count=1');
mutations.bad_channel_range = single_mutation(mutate_u32(base, 80, priWords, true), 12, 'move ch1 start to PRI end');
mutations.hold_zero = single_mutation(mutate_u32(base, 64, 0, true), 13, 'set ch0 hold=0');
mutations.bad_lut_length = single_mutation(mutate_u32(base, 68, 0, true), 14, 'set ch0 LUT length=0');
coverage = double(ch0.lut_length) * double(ch0.lut_hold_cycles) + 1;
mutations.bad_coverage = single_mutation(mutate_u32(base, 52, coverage, true), 14, 'increase ch0 length beyond coverage');
mutations.bad_layout = single_mutation(mutate_u32(base, 104, double(ch1.lut_payload_offset) + 1, true), 15, 'offset ch1 payload by one byte');
mutations.bad_format = single_mutation(mutate_u32(base, 44, 2, true), 15, 'set lut_format=2');
mutations.bad_channel_crc = single_mutation(mutate_u32(base, 76, bitxor(ch0.lut_crc32, uint32(1)), true), 16, 'flip stored ch0 CRC');
duplicateMutation.frames = {base, duplicate};
duplicateMutation.expected_status = uint32(17);
duplicateMutation.description = 'same transaction ID with different valid CRC/content';
mutations.duplicate_conflict = duplicateMutation;
end

function result = single_mutation(frame, status, description)
result.frame = uint8(frame(:));
result.expected_status = uint32(status);
result.description = description;
end

function output = mutate_u8(input, offset, value, recalculate)
output = input;
output(offset + 1) = uint8(value);
if recalculate, output(1:128) = finalize_header(output(1:128)); end
end

function output = mutate_u16(input, offset, value, recalculate)
output = put_u16le(input, offset, uint16(value));
if recalculate, output(1:128) = finalize_header(output(1:128)); end
end

function output = mutate_u32(input, offset, value, recalculate)
output = put_u32le(input, offset, uint32(value));
if recalculate, output(1:128) = finalize_header(output(1:128)); end
end

function header = finalize_header(header)
header = put_u32le(header, 24, uint32(0));
header = put_u32le(header, 24, header_crc(header));
end
