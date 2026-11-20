classdef OfflineHostDriver < handle
% Controller facade using the real FPGA adapter and real host protocol drivers.
% Only service wait and byte exchange are replaced, so no hardware is reachable.
properties
    Adapter
    Peer
    Progress=[]
end
methods
    function obj=OfflineHostDriver(root,peer)
        obj.Peer=peer;
        commands=struct('waveform',@(action,cfg)obj.waveform(action,cfg), ...
            'hop',@(varargin)obj.hop(varargin{:}),'wait',@(~,~,~)[]);
        obj.Adapter=radarlab.FpgaAdapter(root,commands);
    end
    function out=waveform(obj,action,cfg)
        cfg.fpga.exchangeFcn=@(packet)obj.Peer.exchange(packet);
        out=waveform_controller(action,cfg);
    end
    function out=hop(obj,action,cfg,varargin)
        cfg.fpga.exchangeFcn=@(packet)obj.Peer.exchange(packet);
        out=cw_hop_control(action,cfg,varargin{:});
    end
    function out=connectFpga(obj,settings),out=obj.Adapter.connect(settings);end
    function configureEndpoint(obj,settings),obj.Adapter.configureEndpoint(settings);end
    function disconnectFpga(obj),obj.Adapter.disconnect();end
    function disconnectScope(~),end
    function close(obj),obj.disconnectFpga();end
    function out=preload(obj,compiled),out=obj.Adapter.preload(compiled);end
    function out=start(obj),out=obj.Adapter.start();end
    function out=stop(obj),out=obj.Adapter.stop();end
    function out=status(obj),out=obj.Adapter.status();end
end
end
