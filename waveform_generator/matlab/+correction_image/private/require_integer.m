function value = require_integer(input, minimum, maximum, name)
%REQUIRE_INTEGER Validate before narrowing; return an exact double integer.
if ~(isnumeric(input) && isreal(input) && isscalar(input))
    error('WP8A:Validation', '%s must be a real numeric scalar', name);
end
value = double(input);
if ~(isfinite(value) && fix(value) == value && value >= minimum && value <= maximum)
    error('WP8A:Validation', '%s outside [%g, %g]', name, minimum, maximum);
end
end
