classdef Paths
 %PATHS Resolve the root paths.json without user names or working-directory state.
 methods (Static)
  function p=get(root)
   if nargin<1,root=fileparts(fileparts(mfilename('fullpath')));end
   project=fileparts(root);manifest=fullfile(project,'paths.json');
   while ~isfile(manifest)
    parent=fileparts(project);if strcmp(parent,project),break,end
    project=parent;manifest=fullfile(project,'paths.json');
   end
   try
    document=jsondecode(fileread(manifest));
    assert(isstruct(document) && isscalar(document) && document.schema_version==1 && ...
     strcmp(document.relative_to,'project_root') && isstruct(document.paths) && isscalar(document.paths));
    names={'app_dir','matlab_source_dir','helper_scripts_dir','python_executable', ...
     'python_compiler','python_modules_dir','path_resolver_script','user_config_file', ...
     'instruments_config_file','capabilities_file','data_dir','log_dir','models_dir','presets_dir','temporary_dir'};
    p=struct();
    for k=1:numel(names)
     name=names{k};value=document.paths.(name);
     assert(ischar(value) && (isrow(value) || isempty(value)) && ~any(value==char(0)));
     if isempty(value)
      assert(strcmp(name,'temporary_dir'));p.(name)=tempdir;
     else,p.(name)=radarlab.Paths.resolve(project,value);end
    end
    p.project_root=project;p.manifest=manifest;
   catch cause
    errorWithCause=MException('Radar:Paths','无法读取项目路径配置：%s。请检查 paths.json。',manifest);
    throwAsCaller(addCause(errorWithCause,cause));
   end
  end

  function path=resolve(project,value)
   value=char(value);value=strrep(strrep(value,'\',filesep),'/',filesep);
   assert(isempty(regexp(value,'^[A-Za-z]:[^\\/]','once')) && ...
    isempty(regexp(value,'^[A-Za-z]:$','once')),'Radar:Paths','路径不能使用盘符相对形式：%s',value);
   if isempty(regexp(value,'^([A-Za-z]:[\\/]|[\\/])','once')),path=fullfile(project,value);else,path=value;end
  end

  function set(root,key,value)
   p=radarlab.Paths.get(root);
   assert(isfield(p,key) && ~ismember(key,{'project_root','manifest','app_dir'}),'Radar:Paths','不可修改的路径项：%s',key);
   document=jsondecode(fileread(p.manifest));
   path=radarlab.Paths.resolve(p.project_root,value);
   document.paths.(key)=radarlab.Paths.relative(p.project_root,path);
   radarlab.AtomicFile.writeJson(p.manifest,document);
  end

  function value=relative(project,path)
   project=regexprep(strrep(project,'\','/'),'/+$','');value=strrep(path,'\','/');
   left=value;right=[project '/'];if ispc,left=lower(left);right=lower(right);end
   if startsWith(left,right),value=value(numel(right)+1:end);end
  end

  function path=model(root,value)
   if isempty(value),path='';return,end
   p=radarlab.Paths.get(root);value=strrep(char(value),'\','/');
   if startsWith(value,'@models/'),path=fullfile(p.models_dir,value(9:end));
   elseif startsWith(value,'resources/models/'),path=fullfile(p.models_dir,value(18:end));
   else,path=radarlab.Paths.resolve(root,value);end
  end
 end
end
