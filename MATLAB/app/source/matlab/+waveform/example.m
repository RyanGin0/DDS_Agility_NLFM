function cfg=example(mode)
%EXAMPLE Independent waveform presets; network operations require an explicit action.
if nargin<1,mode="NLFM_DEMO";end
cfg.operation="preview";cfg.mode=string(mode);
% Bind expected_build_id from the final matching Vitis manifest before output.
cfg.fpga=struct('host','192.168.1.10','port',5001,'timeout_s',5);
cfg.schema=3;cfg.lab=struct('enabled',true);
cfg.scope=struct('profile','EXR258A','host','192.168.1.20','port',5025);
cfg.dac.nyquist=[1 1];cfg.pri_us=40;
p=struct('kind','NLFM','start_MHz',100,'stop_MHz',900,'width_us',20,'delay_us',0,'amplitude',.7,'phase_deg',0);
cfg.ch=[p p];cfg.ch(2).delay_us=20;
cfg.nlfm.shape='quadratic';cfg.compensation=false;
switch cfg.mode
    case "LFM_QUALITY"
        cfg.ch(1).kind='LFM';cfg.ch(2).kind='LFM';cfg.compensation=true;
        % Provide cfg.quality models/mapping/target/options for the measured setup.
    case "NLFM_DEMO"
    otherwise,error('Waveform:Mode','Unknown mode');
end
end
