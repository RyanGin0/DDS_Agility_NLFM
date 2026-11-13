function bytes = readIeeeBlock(readExact, maximum)
%READIEEEBLOCK Read one definite IEEE 488.2 block, including its terminator.
% readExact(count) must return exactly count uint8 bytes or throw. The caller
% owns its transport deadline and must discard the connection after failure.
% A single decoder is shared by persistent GUI and standalone scope clients.
validateattributes(readExact, {'function_handle'}, {'scalar'});
validateattributes(maximum, {'numeric'}, ...
    {'scalar','real','finite','integer','nonnegative','<=',2^31-1});

prefix = take(2);
if prefix(1) ~= uint8('#') || prefix(2) < uint8('1') || prefix(2) > uint8('9')
    error('Waveform:ScopeBlock', 'Require a definite IEEE block (#1 through #9).');
end
digits = take(double(prefix(2) - uint8('0')));
if any(digits < uint8('0') | digits > uint8('9'))
    error('Waveform:ScopeBlock', 'IEEE block byte count must contain decimal digits only.');
end
count = str2double(char(digits.'));
if count > maximum
    error('Waveform:ScopeBlock', 'IEEE block exceeds the configured transfer bound.');
end
payload = take(count);
ending = take(1);
if ending == 13
    ending = [ending; take(1)];
end
if ending(end) ~= 10
    error('Waveform:ScopeBlock', 'Missing binary block line terminator.');
end
bytes = [prefix; digits; payload; ending];

    function value = take(count)
        value = readExact(count);
        if ~isa(value, 'uint8') || (~isempty(value) && ~isvector(value)) || numel(value) ~= count
            error('Waveform:ScopeBlock', 'Transport returned an incomplete binary block.');
        end
        value = value(:);
    end
end
