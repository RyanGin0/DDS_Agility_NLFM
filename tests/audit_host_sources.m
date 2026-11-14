function audit_host_sources
% Per-file Code Analyzer evidence; diagnostics are not functional coverage.
root=fileparts(fileparts(mfilename('fullpath')));
paths={fullfile(root,'MATLAB','app','+radarlab'),fullfile(root,'MATLAB','app','source','matlab')};
records=struct('file',{},'diagnostics',{});
for k=1:numel(paths)
 files=dir(fullfile(paths{k},'**','*.m'));
 for j=1:numel(files)
  file=fullfile(files(j).folder,files(j).name);
  issues=checkcode(file,'-id');
  records(end+1)=struct('file',strrep(file(numel(root)+2:end),'\','/'),'diagnostics',issues); %#ok<AGROW>
 end
end
addpath(fullfile(root,'MATLAB','app'));
radarlab.AtomicFile.writeJson(fullfile(root,'audit','matlab_code_analyzer.json'),records);
fprintf('Code Analyzer scanned %d MATLAB source files.\n',numel(records));
end
