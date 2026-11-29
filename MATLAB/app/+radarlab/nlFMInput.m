function f = nlFMInput(c)
%NLFMINPUT Resolve a MATLAB function or a two-column seconds/Hz table.
input=c.nlfm_input;
if isa(input,'function_handle')
    f=input;
    return
end
if ischar(input) || (isstring(input) && isscalar(input))
    [folder,name,ext]=fileparts(char(input));
    assert(isfile(input),'Radar:NLFMInput','Cannot find the NLFM input file.');
    if strcmpi(ext,'.m')
        assert(isvarname(name),'Radar:NLFMInput','The file must define a MATLAB function.');
        f=@(t) callFile(folder,name,t);
        return
    end
    input=readmatrix(input);
end
validateattributes(input,{'numeric'},{'2d','real','finite','ncols',2});
assert(size(input,1)>=2 && input(1,1)==0 && input(end,1)>=c.pulse_s && all(diff(input(:,1))>0), ...
    'Radar:NLFMInput','Times must increase from zero and cover the pulse.');
f=@(t) interp1(input(:,1),input(:,2),t,'linear');
end

function hz=callFile(folder,name,t)
if isempty(folder), folder=pwd; end
saved=path;
cleanup=onCleanup(@() path(saved));
addpath(folder,'-begin');
assert(strcmpi(which(name),fullfile(folder,[name '.m'])),'Radar:NLFMInput','MATLAB resolved another function with the same name.');
hz=feval(name,t);
end
