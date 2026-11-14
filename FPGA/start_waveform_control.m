% Open the integrated current GUI. Opening it never connects to hardware.
% Historical MATLAB implementation is available in Git history.
projectRoot=fileparts(fileparts(mfilename('fullpath')));
run(fullfile(projectRoot,'MATLAB','open_lab.m'));

