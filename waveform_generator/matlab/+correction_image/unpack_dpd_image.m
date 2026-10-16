function result = unpack_dpd_image(bytes)
%UNPACK_DPD_IMAGE Return decoded config plus deterministic validation result.
result = correction_image.validate_frame(bytes);
if result.ok && result.frame.message_type ~= hex2dec('10')
    result = error_result(3, 6, hex2dec('10'), result.frame.message_type, result.frame);
end
end
