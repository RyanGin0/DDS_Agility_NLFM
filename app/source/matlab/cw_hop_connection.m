function cfg=cw_hop_connection(workspaceRoot,host,port)
% Network-only CWQ2 settings. Actual identity is checked by the protocol driver.
if nargin<2,host='192.168.1.10';end
if nargin<3,port=5001;end
s=waveform_config('defaults','nlfm');s.fpga_host=host;s.fpga_port=port;
cfg=waveform_config(s,workspaceRoot,true);
end
