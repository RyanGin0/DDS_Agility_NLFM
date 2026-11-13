% Open the integrated current GUI. Opening it never connects to hardware.
% The old matlab/ tree is retained only for historical analysis/regression.
projectRoot=fileparts(fileparts(mfilename('fullpath')));
run(fullfile(projectRoot,'open_lab.m'));

