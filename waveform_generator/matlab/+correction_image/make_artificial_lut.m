function lut = make_artificial_lut(kind, length, options)
%MAKE_ARTIFICIAL_LUT Build constant/vector or phase/amplitude step codewords.
if nargin < 3, options = struct(); end
length = require_integer(length, 1, 65536, 'length');
if ~isstruct(options) || ~isscalar(options)
    error('WP8A:Validation', 'options must be a scalar struct');
end
kind = lower(char(kind));
switch kind
    case 'identity'
        lut = correction_image.make_identity_lut(length);
        return;
    case {'constant','manual','vector'}
        phase = expand_pattern(get_option(options, 'phase', 0), length, 'phase');
        amplitude = expand_pattern(get_option(options, 'amplitude', 65535), length, 'amplitude');
    case 'phase_step'
        step = require_integer(get_required(options, 'step_index'), 0, length, 'step_index');
        low = require_integer(get_required(options, 'phase_low'), 0, 65535, 'phase_low');
        high = require_integer(get_required(options, 'phase_high'), 0, 65535, 'phase_high');
        phase = uint16([repmat(low, step, 1); repmat(high, length - step, 1)]);
        amplitude = expand_pattern(get_option(options, 'amplitude', 65535), length, 'amplitude');
    case 'amplitude_step'
        step = require_integer(get_required(options, 'step_index'), 0, length, 'step_index');
        low = require_integer(get_required(options, 'amplitude_low'), 0, 65535, 'amplitude_low');
        high = require_integer(get_required(options, 'amplitude_high'), 0, 65535, 'amplitude_high');
        amplitude = uint16([repmat(low, step, 1); repmat(high, length - step, 1)]);
        phase = expand_pattern(get_option(options, 'phase', 0), length, 'phase');
    otherwise
        error('WP8A:Validation', 'unsupported artificial LUT kind %s', kind);
end
lut = bitor(bitshift(uint32(amplitude(:)), 16), uint32(phase(:)));
end

function values = expand_pattern(input, length, name)
if ~(isnumeric(input) && isreal(input) && isvector(input))
    error('WP8A:Validation', '%s must be numeric', name);
end
if isscalar(input)
    scalar = require_integer(input, 0, 65535, name);
    values = repmat(uint16(scalar), length, 1);
elseif numel(input) == length
    data = double(input(:));
    if any(~isfinite(data)) || any(fix(data) ~= data) || any(data < 0) || any(data > 65535)
        error('WP8A:Validation', '%s contains a non-u16 value', name);
    end
    values = uint16(data);
else
    error('WP8A:Validation', '%s length mismatch', name);
end
end

function value = get_option(options, name, fallback)
if isfield(options, name), value = options.(name); else, value = fallback; end
end

function value = get_required(options, name)
if ~isfield(options, name), error('WP8A:Validation', 'missing option %s', name); end
value = options.(name);
end
