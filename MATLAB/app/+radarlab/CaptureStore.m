classdef CaptureStore
 %CAPTURESTORE Capture folders, previous revisions and complete file writes.
 properties (SetAccess=private)
  Mock=false
 end
 methods
  function o=CaptureStore(mock)
   validateattributes(mock,{'logical'},{'scalar'});o.Mock=mock;
  end

  function [folder,archive]=newFolder(o,dataRoot,name,mode)
   dataRoot=radarlab.ConfigStore.textScalar(dataRoot,'数据目录',false);
   name=radarlab.ConfigStore.textScalar(name,'采集名称',true);
   mode=radarlab.ConfigStore.textScalar(mode,'波形类型',false);
   assert(ismember(mode,{'CW','LFM','NLFM','HOP'}),'Radar:Config','未知波形类型。');
   if ~isfolder(dataRoot)
    [ok,msg]=mkdir(dataRoot);assert(ok,'Radar:Directory','无法创建数据目录：%s',msg);
   end
   label=regexprep(name,'[<>:"/\\|?*\x00-\x1F]','_');
   label=regexprep(strtrim(label),'[. ]+$','');label=label(1:min(60,numel(label)));
   if isempty(label),label=[char(datetime('now','Format','yyyyMMdd_HHmmss_SSS')) '_' mode];end
   assert(isempty(regexpi(label,'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])($|\.)','once')), ...
    'Radar:Directory','采集名称是 Windows 保留名称，请更换。');
   assert(~strcmpi(label,'.previous'),'Radar:Directory','采集名称 .previous 用于历史归档，请更换。');
   folder=fullfile(dataRoot,label);
   radarlab.CaptureStore.assertChild(dataRoot,folder);
   assert(~isfile(folder),'Radar:Directory','采集目录名称已被普通文件占用。');
   if isfolder(folder) && o.Mock
    receipt=fullfile(folder,'transaction.json');
    if isfile(receipt)
     previous=jsondecode(fileread(receipt));
     assert(isstruct(previous) && isscalar(previous) && isfield(previous,'mock') && ...
      islogical(previous.mock) && isscalar(previous.mock) && previous.mock, ...
      'Radar:MockDataIsolation','模拟设备禁止覆盖真实实验目录。');
    else
     entries=dir(folder);
     assert(all(ismember({entries.name},{'.','..'})),'Radar:MockDataIsolation', ...
      '模拟设备禁止覆盖已有非模拟目录。');
    end
   end
   archive='';if isfolder(folder),archive=o.archivePrevious(folder);end
   [ok,msg]=mkdir(folder);assert(ok,'Radar:Directory','数据目录不可写，请选择新目录：%s',msg);
  end

  function save(~,folder,record,capture,analysis,log)
   assert(isfolder(folder),'Radar:Directory','采集目录不存在。');
   % Each file is staged independently. A receipt can claim persistence is
   % complete only after every payload has been written successfully.
   receipt=fullfile(folder,'transaction.json');
   record.persistence_state='writing';record.persistence_error='';
   radarlab.AtomicFile.writeJson(receipt,record);
   try
    if ~isempty(capture)
     radarlab.AtomicFile.writeMat(fullfile(folder,'experiment.mat'),struct('capture',capture,'analysis',analysis));
     radarlab.AtomicFile.writeJson(fullfile(folder,'config.json'),capture.config);
     % Explicit [] invalidates an older export after its analysis origin changes.
     radarlab.AtomicFile.writeJson(fullfile(folder,'analysis.json'),analysis);
    end
    lines=strjoin(log,newline);if ~isempty(log),lines=[lines newline];end
    radarlab.AtomicFile.writeText(fullfile(folder,'operations.log'),lines);
    record.persistence_state='complete';
    record.saved_at=char(datetime('now','Format','yyyy-MM-dd HH:mm:ss.SSS'));
    radarlab.AtomicFile.writeJson(receipt,record);
   catch err
    record.persistence_state='failed';record.persistence_error=err.message;
    try,radarlab.AtomicFile.writeJson(receipt,record);catch,end
    rethrow(err);
   end
  end
 end

 methods (Access=private)
  function archive=archivePrevious(~,folder)
   files={'experiment.mat','raw_scope.mat','config.json','transaction.json','analysis.json', ...
    'operations.log','capture.png','analysis.png','stft.png','residual.png','spectrum.png'};
   files=files(cellfun(@(name)isfile(fullfile(folder,name)),files));
   archive='';if isempty(files),return,end
   parent=fullfile(folder,'.previous');radarlab.CaptureStore.assertChild(folder,parent);
   archive=fullfile(parent,radarlab.id());radarlab.CaptureStore.assertChild(parent,archive);
   [ok,message]=mkdir(archive);assert(ok,'Radar:Directory','无法归档旧采集：%s',message);
   moved={};
   try
    for k=1:numel(files)
     name=files{k};[ok,message]=movefile(fullfile(folder,name),fullfile(archive,name));
     assert(ok,'Radar:Directory','无法归档旧采集文件 %s：%s',name,message);
     moved{end+1}=name; %#ok<AGROW>
    end
   catch err
    for k=numel(moved):-1:1
     name=moved{k};
     try,movefile(fullfile(archive,name),fullfile(folder,name));catch,end
    end
    % Any failed rollback remains in this archive, never deleted.
    rethrow(addCause(err,MException('Radar:Archive','旧数据保留在原目录或归档目录：%s',archive)));
   end
  end
 end

 methods (Static,Access=private)
  function assertChild(parent,child)
   % Canonical paths also catch existing directory junctions/symlinks that
   % would otherwise send a named capture or its archive outside its parent.
   root=fileparts(fileparts(mfilename('fullpath')));
   paths=radarlab.Paths.get(root);
   args={paths.python_executable,'-I','-B',paths.path_resolver_script,parent,child};
   command=strjoin(cellfun(@waveform.quoteCommandArgument,args,'UniformOutput',false),' ');
   [code,result]=system(command);
   assert(code==0,'Radar:Directory','无法校验数据目录：%s',result);
   paths=jsondecode(result);parent=char(paths{1});child=char(paths{2});
   if ispc,parent=lower(parent);child=lower(child);end
   parent=regexprep(parent,'[\\/]+$','');
   assert(startsWith(child,[parent filesep]),'Radar:Directory', ...
    '采集目录或归档目录解析到数据目录之外，请更换名称或目录。');
  end
 end
end
