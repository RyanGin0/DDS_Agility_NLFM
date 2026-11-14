function report=configureRuntime(paths)
%CONFIGURERUNTIME Honor the project setting for every UI entry point.
% The launcher flag alone does not cover an already-running MATLAB session.
% This limits computational threads; it does not disable the LXE compiler.
document=jsondecode(fileread(paths.manifest));
requested=false;
if isfield(document,'matlab_startup') && isfield(document.matlab_startup,'single_comp_thread')
 requested=document.matlab_startup.single_comp_thread;
 assert(islogical(requested) && isscalar(requested),'Radar:RuntimeConfig', ...
  'paths.json 中 single_comp_thread 必须为 true 或 false。');
end
before=maxNumCompThreads;
if requested,maxNumCompThreads(1);end
actual=maxNumCompThreads;
assert(~requested || actual==1,'Radar:RuntimeThreads', ...
 '无法启用单计算线程，请关闭 MATLAB 并通过 start_lab.cmd 启动。');
report=struct('version',version,'matlab_root',matlabroot, ...
 'process_id',feature('getpid'),'single_comp_thread_requested',requested, ...
 'previous_max_comp_threads',before,'max_comp_threads',actual, ...
 'lxe_disabled',false);
fprintf('RadarLab runtime: %s; PID=%d; computational threads=%d (previously %d).\n', ...
 report.version,report.process_id,actual,before);
end
