function path = find_scope_file(root,name)
% 指定文件名或完整路径；留空读取根目录最近保存的 scope_*.mat。
if strlength(string(name))==0
    files=dir(fullfile(root,'scope_*.mat'));
    assert(~isempty(files),'根目录没有 scope_*.mat，请先运行 demo_scope_capture.m 或填写已有数据的完整路径。');
    [~,k]=max([files.datenum]);path=fullfile(files(k).folder,files(k).name);
elseif isfile(name)
    path=char(name);
else
    path=fullfile(root,char(name));
end
assert(isfile(path),'找不到数据文件：%s',path);
fprintf('分析文件：%s\n',path);
end
