classdef OfflineFailedScopeDriver < handle
% Exercise a dropped scope connection without opening a network socket.
properties
    ScopeConnected=false
end
methods
    function receipt=connectScope(obj,~)
        obj.ScopeConnected=true;
        receipt=struct('identity','OFFLINE_SCOPE');
    end
    function receipt=readScopeSettings(obj) %#ok<STOUT>
        obj.ScopeConnected=false;
        error('Test:ScopeTransport','The offline scope stream was retired.');
    end
end
end
