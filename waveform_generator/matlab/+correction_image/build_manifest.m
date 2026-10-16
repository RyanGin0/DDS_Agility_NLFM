function manifest = build_manifest(image, modelKind, generatorGitCommit)
%BUILD_MANIFEST Derive all canonical sidecar fields from validated bytes.
bytes = uint8(image(:));
decoded = correction_image.unpack_dpd_image(bytes);
if ~decoded.ok
    error('WP8A:Validation', '%s at byte %u', decoded.status_name, decoded.error.offset);
end
modelKind = char(modelKind);
if ~any(strcmp(modelKind, {'identity','manual'}))
    error('WP8A:Validation', 'model_kind must be identity or manual');
end
generatorGitCommit = char(generatorGitCommit);
if isempty(strtrim(generatorGitCommit))
    error('WP8A:Validation', 'generator_git_commit must be non-empty');
end
if strcmp(modelKind, 'identity') && ...
        (~all(decoded.config.ch0.lut_entries == uint32(hex2dec('FFFF0000'))) || ...
         ~all(decoded.config.ch1.lut_entries == uint32(hex2dec('FFFF0000'))))
    error('WP8A:Validation', 'identity manifest requires identity codewords');
end
frame = decoded.frame;
manifest.schema_version = 'WP8A-DPDIMG-1.0';
manifest.wire_protocol = 'DPD1-1.0';
manifest.endianness = 'little';
manifest.image_sha256 = sha256_hex(bytes);
manifest.image_bytes = numel(bytes);
manifest.model_kind = modelKind;
manifest.generator_git_commit = generatorGitCommit;
manifest.transaction_id = frame.transaction_id;
manifest.pri_max = frame.pri_max;
manifest.dpd_enable = frame.dpd_enable;
manifest.lut_format = frame.lut_format;
manifest.entry_format = 'uint32_le:{amp_u16[31:16],phase_u16[15:0]}';
manifest.payload_bytes = frame.payload_bytes;
manifest.payload_crc32 = sprintf('0x%08X', frame.payload_crc32);
manifest.header_crc32 = sprintf('0x%08X', frame.header_crc32);
manifest.channels = [channel_manifest(frame.ch0) channel_manifest(frame.ch1)];
end

function output = channel_manifest(channel)
output.start_word = channel.start_word;
output.length_words = channel.length_words;
output.f_cw = sprintf('0x%08X', channel.f_cw);
output.k_cw = sprintf('0x%08X', channel.k_cw);
output.k_cw_signed = correction_image.wire_u32_to_s32(channel.k_cw);
output.lut_hold_cycles = channel.lut_hold_cycles;
output.lut_length = channel.lut_length;
output.lut_payload_offset = channel.lut_payload_offset;
output.lut_crc32 = sprintf('0x%08X', channel.lut_crc32);
end
