if verLessThan('matlab','9.10')
 error('Radar:MATLABVersion','需要 MATLAB R2021a 或更新版本。');
end
% 打开实验平台。启动时不连接设备、不启动输出。
packageRoot = fileparts(mfilename('fullpath'));
pathConfig = jsondecode(fileread(fullfile(packageRoot, 'paths.json')));
appRoot = char(pathConfig.paths.app_dir);
if isempty(regexp(appRoot, '^([A-Za-z]:[\\/]|[\\/])', 'once'))
 appRoot = fullfile(packageRoot, appRoot);
end
addpath(appRoot);
directApp = radarlab.open(appRoot);
