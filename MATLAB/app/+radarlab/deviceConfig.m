function cfg=deviceConfig(root,settings,requireFirmware)
%DEVICECONFIG Build adapter settings without connecting to any device.
% Firmware identity belongs to FPGA operations. A scope-only connection does
% not depend on the presence of the FPGA deployment manifest.
if nargin<3,requireFirmware=true;end
assert(isstruct(settings) && isscalar(settings),'RadarLab:Settings', ...
    '设备设置必须为标量结构。');
if isfield(settings,'fpga')
    cfg=settings;
else
    cfg=waveform_config(settings,root,true);
end
if isfield(settings,'scope_port'),cfg.scope.port=settings.scope_port;end
if isfield(settings,'fpga_timeout_s'),cfg.fpga.timeout_s=settings.fpga_timeout_s;end
cfg.ui=struct('plot',false,'verbose',false);
if requireFirmware
    capabilities=radarlab.capabilities(root);
    cfg.fpga.expected_build_id=capabilities.expected_build_id32;
end
end
