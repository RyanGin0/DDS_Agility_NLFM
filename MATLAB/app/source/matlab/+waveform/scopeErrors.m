function code=scopeErrors(reply)
%SCOPEERRORS Accept the Infiniium numeric or code,message error reply.
reply=strtrim(char(reply));
token=regexp(reply,'^([+-]?\d+)\s*(?:,.*)?$','tokens','once');
if isempty(token),error('Waveform:ScopeReply','Unrecognized scope error reply: %s',reply);end
code=str2double(token{1});
if ~isfinite(code) || code~=0,error('Waveform:ScopeError','Scope error: %s',reply);end
end
