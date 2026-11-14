classdef Hardware < handle
%HARDWARE Compatibility facade for independent real-device adapters.
% Construction never connects, programs or starts hardware. Public method
% names and read-only receipts remain compatible with Controller and scripts.
properties (SetAccess=private)
    Root
end
properties (Dependent, SetAccess=private)
    Cfg
    ScopeCfg
    FpgaConnected
    ScopeConnected
    ScopeClient
    ScopeIdentity
    CaptureId
    Armed
    Complete
    Cancelled
    LastStatus
    IsHop
    LastScopeSettings
end
properties (Dependent)
    Progress
end
properties (Access=private)
    Fpga
    Scope
end
methods
    function obj=Hardware(root,scopeClientFactory)
        obj.Root=char(root);
        obj.Fpga=radarlab.FpgaAdapter(obj.Root);
        if nargin<2,scopeClientFactory=@tcpclient;end
        obj.Scope=radarlab.ScopeAdapter(obj.Root,scopeClientFactory);
    end
    function configureEndpoint(obj,settings),obj.Fpga.configureEndpoint(settings);end
    function out=connectFpga(obj,settings),out=obj.Fpga.connect(settings);end
    function disconnectFpga(obj),obj.Fpga.disconnect();end
    function out=preload(obj,compiled),out=obj.Fpga.preload(compiled);end
    function out=start(obj),out=obj.Fpga.start();end
    function out=stop(obj),out=obj.Fpga.stop();end
    function out=status(obj),out=obj.Fpga.status();end
    function out=connectScope(obj,settings),out=obj.Scope.connect(settings);end
    function disconnectScope(obj),obj.Scope.disconnect();end
    function out=readScopeSettings(obj),out=obj.Scope.readSettings();end
    function out=applyScope(obj,settings),out=obj.Scope.apply(settings);end
    function out=armScope(obj,varargin),out=obj.Scope.arm(varargin{:});end
    function yes=scopeComplete(obj),yes=obj.Scope.isComplete();end
    function out=readScope(obj,varargin),out=obj.Scope.readFresh(varargin{:});end
    function out=readCurrentScope(obj,varargin),out=obj.Scope.readCurrent(varargin{:});end
    function cancelScope(obj),obj.Scope.cancel();end
    function close(obj)
        obj.disconnectAll();
    end
    function v=get.Cfg(obj),v=obj.Fpga.Cfg;end
    function v=get.ScopeCfg(obj),v=obj.Scope.Cfg;end
    function v=get.FpgaConnected(obj),v=obj.Fpga.Connected;end
    function v=get.ScopeConnected(obj),v=obj.Scope.Connected;end
    function v=get.ScopeClient(obj),v=obj.Scope.Client;end
    function v=get.ScopeIdentity(obj),v=obj.Scope.Identity;end
    function v=get.CaptureId(obj),v=obj.Scope.CaptureId;end
    function v=get.Armed(obj),v=obj.Scope.Armed;end
    function v=get.Complete(obj),v=obj.Scope.Complete;end
    function v=get.Cancelled(obj),v=obj.Scope.Cancelled;end
    function v=get.LastStatus(obj),v=obj.Fpga.LastStatus;end
    function v=get.IsHop(obj),v=obj.Fpga.IsHop;end
    function v=get.LastScopeSettings(obj),v=obj.Scope.LastSettings;end
    function v=get.Progress(obj),v=obj.Fpga.Progress;end
    function set.Progress(obj,value)
        assert(isempty(value) || isa(value,'function_handle'),'RadarLab:Progress', ...
            '进度回调必须为空或函数句柄。');
        obj.Fpga.Progress=value;
    end
end
methods (Access=private)
    function disconnectAll(obj)
        obj.Scope.disconnect();
        obj.Fpga.disconnect();
    end
end
end
