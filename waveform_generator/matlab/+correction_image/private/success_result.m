function result = success_result(frame, config)
%SUCCESS_RESULT Construct deterministic validation success result.
if nargin < 2, config = []; end
result.ok = true;
result.status = uint32(0);
result.status_name = 'OK';
result.error = struct('code', uint32(0), 'offset', uint32(hex2dec('FFFFFFFF')), ...
    'expected', uint32(0), 'observed', uint32(0));
result.frame = frame;
result.config = config;
end
