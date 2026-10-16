% Open the RF waveform and frequency-hopping controls without device access.
projectRoot=fileparts(mfilename('fullpath'));
addpath(fullfile(projectRoot,'matlab'));
waveformPanel=waveform_control_panel(projectRoot);
