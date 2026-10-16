function result = error_result(status, offset, expected, observed, frame)
%ERROR_RESULT Construct deterministic validation failure result.
if nargin < 5, frame = struct(); end
result.ok = false;
result.status = uint32(status);
result.status_name = status_name(status);
result.error = struct('code', uint32(status), 'offset', uint32(offset), ...
    'expected', uint32(expected), 'observed', uint32(observed));
result.frame = frame;
result.config = [];
end
