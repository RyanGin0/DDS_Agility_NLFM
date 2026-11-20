function quoted=quoteCommandArgument(value)
%QUOTECOMMANDARGUMENT Protect one literal argument passed to MATLAB SYSTEM.
% This is intentionally limited to the compiler's local executable, paths,
% and fixed flags. Waveform parameters belong in JSON, never in a command.
if isstring(value) && isscalar(value),value=char(value);end
assert(ischar(value) && isrow(value) && ~isempty(value), ...
    'Waveform:Path','Command arguments must be nonempty scalar text.');
if any(ismember(value,[char(0),char(10),char(13)]))
    error('Waveform:Path','Command arguments cannot contain NUL or line breaks.');
end
if ispc
    % cmd.exe expands %%NAME%% even inside double quotes. Reject expansion
    % tokens and embedded quotes instead of silently changing a path.
    if any(ismember(value,'"%!'))
        error('Waveform:Path','Windows command paths cannot contain quotes, %% or !.');
    end
    % Windows argv parsing treats backslashes immediately before a quote
    % specially. Double the trailing run so a directory separator cannot
    % escape the closing quote and merge the following arguments.
    trailing=regexp(value,'\\+$','match','once');
    quoted=['"' value trailing '"'];
else
    apostrophe=char(39);
    quoted=[apostrophe strrep(value,apostrophe,[apostrophe '"' apostrophe '"' apostrophe]) apostrophe];
end
end
