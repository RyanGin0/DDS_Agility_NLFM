function value=id()
% MATLAB-provided unique temporary basename; no Java dependency.
[~,unique]=fileparts(tempname);value=[char(datetime('now','Format','yyyyMMddHHmmssSSS')) '_' unique];
end
