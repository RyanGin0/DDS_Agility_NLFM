function yes=isTransientConnectionError(e)
% Retry only read-only connection transport failures, never identity rejection.
text=lower([e.identifier ' ' e.message]);
reject={'version','identity','serial','build','mismatch','版本','身份','序列号','不匹配','protocol','协议'};
transport={'timeout','timed out','tcpclient','connection refused','connection reset','socket','network','超时','拒绝连接','连接被拒绝','网络','无法连接','连接已断开'};
yes=~any(contains(text,reject)) && any(contains(text,transport));
end
