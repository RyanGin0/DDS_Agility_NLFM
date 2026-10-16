function length = structural_lut_length(durationSeconds, holdCycles)
%STRUCTURAL_LUT_LENGTH Ceil(words/hold), rejecting depth above 65536.
words = correction_image.duration_to_channel_words(durationSeconds);
hold = require_integer(holdCycles, 1, 4294967295, 'holdCycles');
length = ceil(words / hold);
if length > 65536
    error('WP8A:Validation', 'LUT candidate exceeds 65536 entries');
end
end
