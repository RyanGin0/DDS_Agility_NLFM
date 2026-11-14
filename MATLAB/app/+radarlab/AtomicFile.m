classdef AtomicFile
 %ATOMICFILE Stage one complete file before replacing its destination.
 % The staging file stays on the destination filesystem. This is a
 % single-file failure boundary, not a power-loss or multi-file transaction.
 methods (Static)
  function writeJson(path,value)
   payload=unicode2native(jsonencode(value,PrettyPrint=true),'UTF-8');
   radarlab.AtomicFile.writeBytes(path,payload);
  end

  function writeText(path,value)
   payload=unicode2native(char(value),'UTF-8');
   radarlab.AtomicFile.writeBytes(path,payload);
  end

  function writeBytes(path,payload)
   [path,folder]=radarlab.AtomicFile.destination(path);
   temporary=radarlab.AtomicFile.temporaryFile(folder,'.tmp');
   cleanup=onCleanup(@()radarlab.AtomicFile.removeTemporary(temporary)); %#ok<NASGU>
   radarlab.AtomicFile.writeAndClose(temporary,payload,path);
   radarlab.AtomicFile.replace(temporary,path);
  end

  function writeMat(path,values)
   assert(isstruct(values) && isscalar(values),'Radar:Write','MAT 内容必须为单个结构体。');
   [path,folder]=radarlab.AtomicFile.destination(path);
   temporary=radarlab.AtomicFile.temporaryFile(folder,'.mat');
   cleanup=onCleanup(@()radarlab.AtomicFile.removeTemporary(temporary)); %#ok<NASGU>
   save(temporary,'-struct','values','-v7.3');
   radarlab.AtomicFile.replace(temporary,path);
  end
 end
 methods (Static,Access=private)
  function temporary=temporaryFile(folder,extension)
   % MATLAB's UUID tempname plus extension can exceed the Windows HDF5
   % path limit even while the intended target filename is still legal.
   lengthBudget=12;
   if ispc,lengthBudget=min(lengthBudget,259-numel(folder)-1-numel(extension));end
   assert(lengthBudget>=6,'Radar:WritePath', ...
    '保存目录过深，请在 paths.json 中配置较短的路径：%s',folder);
   for attempt=1:20
    [~,name]=fileparts(tempname());name=regexprep(lower(name),'[^0-9a-f]','');
    temporary=fullfile(folder,[name(1:lengthBudget) extension]);
    if ~isfile(temporary) && ~isfolder(temporary),return,end
   end
   error('Radar:WriteTemp','无法生成未占用的临时文件：%s',folder);
  end
  function [path,folder]=destination(path)
   assert((ischar(path) && isrow(path)) || (isstring(path) && isscalar(path) && ~ismissing(path)), ...
    'Radar:Write','文件名必须为非空路径文本。');
   path=char(path);
   assert(~isempty(strtrim(path)) && ~any(path==char(0)) && ~isfolder(path), ...
    'Radar:Write','目标必须是文件，不能是空路径或现有目录。');
   folder=fileparts(path);if isempty(folder),folder=pwd;end
   assert(isfolder(folder),'Radar:Write','目标目录不存在：%s',folder);
  end

  function writeAndClose(temporary,payload,target)
   % This scope closes the handle before the outer scope removes a failed
   % staging file. Windows does not permit deletion of open file handles.
   file=fopen(temporary,'wb');
   assert(file>=0,'Radar:Write','无法写入 %s',target);
   cleanup=onCleanup(@()radarlab.AtomicFile.closeIfOpen(file)); %#ok<NASGU>
   count=fwrite(file,payload,'uint8');
   [message,code]=ferror(file);
   assert(count==numel(payload) && code==0,'Radar:Write','文件写入不完整：%s',message);
   status=fclose(file);
   assert(status==0,'Radar:Write','无法完成文件写入：%s',target);
  end

  function replace(temporary,path)
   [ok,message]=movefile(temporary,path,'f');
   assert(ok,'Radar:Write','无法替换 %s：%s',path,message);
  end

  function closeIfOpen(file)
   try,fclose(file);catch,end
  end

  function removeTemporary(path)
   if isfile(path),try,delete(path);catch,end,end
  end
 end
end
