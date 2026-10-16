addpath(fullfile(fileparts(fileparts(fileparts(mfilename('fullpath')))),'matlab'));
root=fileparts(fileparts(fileparts(mfilename('fullpath'))));a=waveform_control_panel(root);
for m={'cw','lfm','quality','nlfm','cw_hopping'}
 a.Mode.Value=m{1};a.Mode.ValueChangedFcn(a.Mode,[]);
 if strcmp(m{1},'quality'),a.Model.Value=fullfile(root,'models/dual_lo_lfm_compensation.mat');end
 out=a.Execute('preview');assert(~isempty(out));fprintf('%s_COMPILE_PASS\n',m{1});
end
p=a.ReadSettings();p.mode='lfm';p.channels{1,2}=9.5;
try,rf_waveform_config(p,root);error('Test:Missed','bad RF accepted');catch e,assert(~strcmp(e.identifier,'Test:Missed'));end
p.mode='quality';p.start=6.5;p.stop=10;p.width=1000;
try,rf_waveform_config(p,root);error('Test:Missed','overlong channel accepted');catch e,assert(~strcmp(e.identifier,'Test:Missed'));end
p.mode='nlfm';p.start=10;p.stop=11;p.width=500;cfg=rf_waveform_config(p,root);waveform.compile(cfg);disp('SINGLE_NLFM_PASS');
p.start=11;p.stop=10;cfg=rf_waveform_config(p,root);waveform.compile(cfg);disp('SINGLE_DOWN_NLFM_PASS');
a.Mode.Value='nlfm';a.Mode.ValueChangedFcn(a.Mode,[]);a.Execute('preview');drawnow;
% Offline compiler and UI checks only; no network operations.
delete(a.Figure);disp('RF_PANEL_OFFLINE_PASS_NO_HARDWARE');

