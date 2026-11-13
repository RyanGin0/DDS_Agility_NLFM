function profile=scopeProfile(p)
%SCOPEPROFILE Resolve one Infiniium model's configured driver capabilities.
% Known models retain legacy defaults. Other models require explicit limits
% and the same documented Infiniium RAW/SCPI protocol; a model name alone
% does not select a different vendor driver or establish hardware validation.
assert(isstruct(p) && isscalar(p),'Waveform:ScopeModel', ...
    'Scope profile must be a scalar structure.');
if isfield(p,'profile')
    model=p.profile;
elseif isfield(p,'model')
    model=p.model;
else
    error('Waveform:ScopeModel','scope.profile (instrument model) is required.');
end
assert((ischar(model) && isrow(model)) || (isstring(model) && isscalar(model)), ...
    'Waveform:ScopeModel','Instrument model must be one text value.');
model=strtrim(char(model));
assert(~isempty(model) && ~any(ismember(model,[char(0),char(10),char(13),','])), ...
    'Waveform:ScopeModel','Instrument model is empty or contains invalid characters.');
profile=struct('model',model,'driver','keysight_infiniium', ...
    'channel_count',[],'nominal_bandwidth_hz',[],'input_modes',{{}}, ...
    'clip_query',false,'bandwidth_query',false,'signal_channel',1);
% Host driver bound for manually requested memory depth.
profile.manual_points_limit=1e8;
switch upper(model)
    case 'UXR0134A'
        profile.channel_count=4;
        profile.nominal_bandwidth_hz=13e9;
        profile.input_modes={'DC50'};
        profile.clip_query=true;
        profile.bandwidth_query=true;
    case 'EXR258A'
        profile.channel_count=8;
        profile.nominal_bandwidth_hz=2.5e9;
        profile.input_modes={'DC50','DC','AC'};
    case 'DSOZ592A'
        % Z-Series: CH1/CH2, 59 GHz / 160 GSa/s in single-channel mode;
        % 33 GHz / 80 GSa/s with both channels. AUX is a trigger input.
        % UXR ADC-clipping and ISIM bandwidth queries are not used here.
        profile.channel_count=2;
        profile.nominal_bandwidth_hz=59e9;
        profile.input_modes={'DC50'};
    otherwise
        required={'driver','channel_count','nominal_bandwidth_hz','input_modes'};
        assert(all(isfield(p,required)),'Waveform:ScopeModel', ...
            'New Infiniium models require driver, channel_count, nominal_bandwidth_hz and input_modes.');
end
names=setdiff(fieldnames(profile),{'model','manual_points_limit'});
for k=1:numel(names)
    name=names{k};
    if isfield(p,name),profile.(name)=p.(name);end
end
assert(isscalar(string(profile.driver)) && strcmp(profile.driver,'keysight_infiniium'), ...
    'Waveform:ScopeModel','No driver is installed for the selected scope protocol.');
profile.driver=char(profile.driver);
validateattributes(profile.channel_count,{'numeric'}, ...
    {'real','scalar','finite','integer','>=',1,'<=',8});
validateattributes(profile.nominal_bandwidth_hz,{'numeric'}, ...
    {'real','scalar','finite','positive'});
validateattributes(profile.signal_channel,{'numeric'}, ...
    {'real','scalar','finite','integer','>=',1,'<=',profile.channel_count});
modes=profile.input_modes;
if ischar(modes) || (isstring(modes) && isscalar(modes))
    modes=strsplit(char(modes),',');
elseif isstring(modes)
    modes=cellstr(modes);
end
assert(iscellstr(modes) && ~isempty(modes),'Waveform:ScopeModel', ...
    'input_modes must contain DC50, DC or AC.');
modes=cellfun(@(value)upper(strtrim(value)),reshape(modes,1,[]),'UniformOutput',false);
assert(all(ismember(modes,{'DC50','DC','AC'})) && numel(unique(modes))==numel(modes), ...
    'Waveform:ScopeModel','input_modes contains an unsupported or duplicate input mode.');
profile.input_modes=modes;
if strcmpi(model,'DSOZ592A')
    assert(profile.channel_count==2 && profile.nominal_bandwidth_hz<=59e9 && ...
        isequal(profile.input_modes,{'DC50'}) && ~profile.clip_query && ~profile.bandwidth_query, ...
        'Waveform:ScopeModel','DSOZ592A requires two DC50 channels; UXR-specific queries are unsupported.');
end
for key={'clip_query','bandwidth_query'}
    value=profile.(key{1});
    validateattributes(value,{'logical','numeric'},{'real','scalar','finite','binary'});
    profile.(key{1})=logical(value);
end
end
