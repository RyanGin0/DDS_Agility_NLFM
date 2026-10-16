function config = validate_config(input)
%VALIDATE_CONFIG Validate without uint32 wrap, then normalize the schema.
if ~isstruct(input) || ~isscalar(input)
    error('WP8A:Validation', 'config must be a scalar struct');
end
required = {'transaction_id','pri_max','dpd_enable','lut_format','ch0','ch1'};
for index = 1:numel(required)
    if ~isfield(input, required{index})
        error('WP8A:Validation', 'missing field %s', required{index});
    end
end
config.transaction_id = uint32(require_integer(input.transaction_id, 1, 4294967295, 'transaction_id'));
config.pri_max = uint32(require_integer(input.pri_max, 0, 399999, 'pri_max'));
config.dpd_enable = uint32(require_integer(input.dpd_enable, 0, 1, 'dpd_enable'));
format = require_integer(input.lut_format, 1, 1, 'lut_format');
config.lut_format = uint32(format);
config.ch0 = normalize_channel(input.ch0, 'ch0');
config.ch1 = normalize_channel(input.ch1, 'ch1');

priWords = double(config.pri_max) + 1;
channels = {config.ch0, config.ch1};
for index = 1:2
    channel = channels{index};
    covered = double(channel.lut_length) * double(channel.lut_hold_cycles);
    if covered < double(channel.length_words)
        error('WP8A:Validation', 'ch%d LUT coverage is insufficient', index - 1);
    end
    if double(channel.start_word) + double(channel.length_words) > priWords
        error('WP8A:Validation', 'ch%d ends beyond PRI', index - 1);
    end
end
ch0End = double(config.ch0.start_word) + double(config.ch0.length_words);
ch1End = double(config.ch1.start_word) + double(config.ch1.length_words);
if double(config.ch0.start_word) > double(config.ch1.start_word) || ...
        ch0End > double(config.ch1.start_word) || ch1End > priWords
    error('WP8A:Validation', 'channels must be ordered and non-overlapping');
end
payloadBytes = (double(config.ch0.lut_length) + double(config.ch1.lut_length)) * 4;
if payloadBytes > 524288
    error('WP8A:Validation', 'payload exceeds 524288 bytes');
end
end

function channel = normalize_channel(input, name)
if ~isstruct(input) || ~isscalar(input)
    error('WP8A:Validation', '%s must be a scalar struct', name);
end
required = {'start_word','length_words','f_cw','k_cw','lut_hold_cycles', ...
    'lut_length','lut_entries'};
for index = 1:numel(required)
    if ~isfield(input, required{index})
        error('WP8A:Validation', 'missing field %s.%s', name, required{index});
    end
end
channel.start_word = uint32(require_integer(input.start_word, 0, 4294967295, [name '.start_word']));
channel.length_words = uint32(require_integer(input.length_words, 1, 200000, [name '.length_words']));
channel.f_cw = uint32(require_integer(input.f_cw, 0, 4294967295, [name '.f_cw']));
channel.k_cw = uint32(require_integer(input.k_cw, 0, 4294967295, [name '.k_cw']));
channel.lut_hold_cycles = uint32(require_integer(input.lut_hold_cycles, 1, 4294967295, [name '.lut_hold_cycles']));
channel.lut_length = uint32(require_integer(input.lut_length, 1, 65536, [name '.lut_length']));
entries = input.lut_entries;
if ~(isnumeric(entries) && isreal(entries) && isvector(entries))
    error('WP8A:Validation', '%s.lut_entries must be a numeric vector', name);
end
if numel(entries) ~= double(channel.lut_length)
    error('WP8A:Validation', '%s.lut_entries length mismatch', name);
end
values = double(entries(:));
if any(~isfinite(values)) || any(fix(values) ~= values) || ...
        any(values < 0) || any(values > 4294967295)
    error('WP8A:Validation', '%s.lut_entries contains a non-u32 value', name);
end
channel.lut_entries = uint32(values);
end
