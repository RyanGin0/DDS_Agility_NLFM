function out=scopeControl(io,p,operation,model,limit)
%SCOPECONTROL Explicit Infiniium operations; called after identity/error checks.
% Official UXR guide 9018-07723: ADER polling p226, INPut p515, DATA p618.
% Official MXR/EXR guide 9018-18183: ADER polling p218, INPut p514, DATA p644.
% https://www.keysight.com/us/en/assets/9018-07723/programming-guides/9018-07723.pdf
% https://www.keysight.com/us/en/assets/9018-18183/programming-guides/9018-18183.pdf
% Z-Series Infiniium programmer guide: 9018-07141 (AUX edge trigger).
% Coupling is INPut (also selects impedance), not probe COUPling.
% No reset, autoscale, automatic trigger fallback or command retry.
if ~isfield(p,'profile'),p.profile=model;end
profile=waveform.scopeProfile(p);
model=profile.model;limit=profile.channel_count;
out=struct('evidence_kind','measured','hardware_or_rf_acceptance',false, ...
    'utc',char(datetime('now','TimeZone','UTC','Format','yyyy-MM-dd''T''HH:mm:ss.SSS''Z''')));
if isfield(p,'transport'),out.evidence_kind='mock';end
switch operation
    case 'settings'
        out.settings=readSettings(io,p,limit);
    case 'apply'
        if ~all(isfield(io,{'query','write'})),error('Waveform:ScopeTransport','Setup requires query/write callbacks.');end
        if ~isfield(p,'settings'),error('Waveform:ScopeSettings','scope.settings required.');end
        s=p.settings;commands=validateSettings(s,profile);
        % Validate every setting before the first write. A failed operation is
        % not rolled back or replayed: query settings before another action.
        requireOne(io.query(':STOP;*OPC?'),'stop completion');
        for k=1:size(commands,1)
            io.write(commands{k,1});waveform.scopeErrors(io.query(':SYSTem:ERRor?'));
            actual=io.query(commands{k,2});verify(actual,commands{k,3},commands{k,2});
        end
        out.requested_settings=s;out.settings=readSettings(io,p,limit);
        out.settings_verified=true;out.acquisition_state='STOPPED';
    case 'single'
        if ~isfield(io,'write'),error('Waveform:ScopeTransport','Single acquisition requires a write callback.');end
        if ~isfield(p,'acquisition_timeout_s'),p.acquisition_timeout_s=10;end
        if ~isfield(p,'poll_interval_s'),p.poll_interval_s=0.1;end
        validateattributes(p.acquisition_timeout_s,{'numeric'},{'scalar','finite','positive','<=',120});
        validateattributes(p.poll_interval_s,{'numeric'},{'scalar','finite','>=',0.01,'<=',1});
        requireOne(io.query(':STOP;*OPC?'),'stop completion');
        requireBit(io.query(':ADER?'),'old acquisition event'); % Read-to-clear; no *CLS.
        io.write(':SINGle');waveform.scopeErrors(io.query(':SYSTem:ERRor?'));
        elapsed=tic;polls=0;completed=false;
        try
            while toc(elapsed)<p.acquisition_timeout_s
                polls=polls+1;
                if requireBit(io.query(':ADER?'),'acquisition event')==1,completed=true;break;end
                pause(min(p.poll_interval_s,max(0,p.acquisition_timeout_s-toc(elapsed))));
            end
        catch failure
            % Failed status/transport never accepts an older acquisition.
            % A bounded STOP is attempted, with no automatic restart/retry.
            try,io.write(':STOP');catch,end
            rethrow(failure);
        end
        if ~completed
            io.write(':STOP');waveform.scopeErrors(io.query(':SYSTem:ERRor?'));
            error('Waveform:ScopeAcquisitionTimeout','No new acquisition completion event within %.3g s; scope stopped, no fresh capture accepted.',p.acquisition_timeout_s);
        end
        requireOne(io.query('*OPC?'),'acquisition analysis completion');
        waveform.scopeErrors(io.query(':SYSTem:ERRor?'));
        out.acquisition_state='COMPLETED';out.completion_verified=true;
        out.completion_marker='ADER=1 followed by OPC=1';out.poll_count=polls;
        out.acquisition_elapsed_s=toc(elapsed);out.trigger_sweep_reply=char(io.query(':TRIGger:SWEep?'));
        out.external_trigger_verified=false; % AUTO may complete without DUT edge.
    case 'screenshot'
        if ~isfield(io,'queryBinary'),error('Waveform:ScopeTransport','Screenshot requires a queryBinary callback.');end
        if ~isfield(p,'screenshot_file'),error('Waveform:ScopeScreenshot','scope.screenshot_file required.');end
        path=char(p.screenshot_file);[folder,~,ext]=fileparts(path);
        if ~strcmpi(ext,'.png') || isfile(path),error('Waveform:ScopeScreenshot','Require a new .png path; existing files are not overwritten.');end
        if isempty(folder),folder=pwd;end
        if ~isfolder(folder),error('Waveform:ScopeScreenshot','Screenshot parent folder must exist.');end
        maximum=16*1024*1024;if isfield(p,'max_block_bytes'),maximum=min(maximum,p.max_block_bytes);end
        bytes=payload(io.queryBinary(':DISPlay:DATA? PNG,SCReen,ON,NORMal'),maximum);
        if numel(bytes)<8 || ~isequal(bytes(1:8),uint8([137;80;78;71;13;10;26;10]))
            error('Waveform:ScopeScreenshot','Instrument response is not a PNG image.');
        end
        waveform.scopeErrors(io.query(':SYSTem:ERRor?'));
        temporary=[tempname(folder) '.png'];clean=onCleanup(@() removeTemporary(temporary));
        f=fopen(temporary,'wb');if f<0,error('Waveform:ScopeScreenshot','Cannot create screenshot file.');end
        closeFile=onCleanup(@() fclose(f));written=fwrite(f,bytes,'uint8');clear closeFile;
        if written~=numel(bytes),error('Waveform:ScopeScreenshot','Incomplete screenshot file write.');end
        try,info=imfinfo(temporary);imread(temporary);catch e,error('Waveform:ScopeScreenshot','PNG decoding failed: %s',e.message);end
        if numel(info)~=1 || ~strcmpi(info.Format,'png') || info.Width<1 || info.Height<1,error('Waveform:ScopeScreenshot','Invalid PNG dimensions/format.');end
        if isfile(path),error('Waveform:ScopeScreenshot','Screenshot target appeared during transfer; refusing overwrite.');end
        [ok,message]=movefile(temporary,path);if ~ok,error('Waveform:ScopeScreenshot','Cannot retain screenshot: %s',message);end
        clear clean;
        out.screenshot_file=path;out.image_width=info.Width;out.image_height=info.Height;
        out.image_bytes=numel(bytes);out.screen_capture_only=true;
        out.acquisition_completion_verified=false; % Screenshot is not fresh-trigger proof.
    otherwise,error('Waveform:ScopeOperation','Unknown scope operation.');
end
end

function s=readSettings(io,p,limit)
% Scope display/setup rows cover all model channels, independent of the RAW
% capture channel selection in scope.channels.
channels=1:limit;
s=struct('timebase_scale_s',number(io.query(':TIMebase:SCALe?')), ...
    'timebase_position_s',number(io.query(':TIMebase:POSition?')), ...
    'acquisition_mode_reply',char(io.query(':ACQuire:MODE?')), ...
    'sample_rate_hz',number(io.query(':ACQuire:SRATe?')), ...
    'acquire_points',number(io.query(':ACQuire:POINts?')), ...
    'acquire_points_auto',logical(requireBit(io.query(':ACQuire:POINts:AUTO?'),'automatic memory depth')));
source=enum(io.query(':TRIGger:EDGE:SOURce?'));
s.trigger=struct('mode',enum(io.query(':TRIGger:MODE?')),'source',source, ...
    'slope',enum(io.query(':TRIGger:EDGE:SLOPe?')),'sweep',enum(io.query(':TRIGger:SWEep?')));
if isfield(p,'settings') && isfield(p.settings,'trigger') && isfield(p.settings.trigger,'hysteresis')
    s.trigger.hysteresis=enum(io.query(':TRIGger:HYSTeresis?'));
end
if ~isempty(regexp(source,'^(CHAN(NEL)?[1-8]|AUX)$','once'))
    s.trigger.level_v=number(io.query([':TRIGger:LEVel? ' source]));
else,s.trigger.level_v=NaN;end
rows=struct('channel',{},'display',{},'scale_v',{},'offset_v',{},'coupling',{});
for c=channels(:).'
    base=sprintf(':CHANnel%d:',c);
    rows(end+1)=struct('channel',c,'display',logical(requireBit(io.query([base 'DISPlay?']),'channel display')), ...
        'scale_v',number(io.query([base 'SCALe?'])),'offset_v',number(io.query([base 'OFFSet?'])), ...
        'coupling',enum(io.query([base 'INPut?']))); %#ok<AGROW>
end
s.channels=rows;waveform.scopeErrors(io.query(':SYSTem:ERRor?'));
positive(s.timebase_scale_s);positive(s.sample_rate_hz);
validateattributes(s.acquire_points,{'numeric'},{'scalar','finite','integer','positive'});
end

function cmds=validateSettings(s,profile)
if ~isstruct(s) || ~isscalar(s),error('Waveform:ScopeSettings','Settings must be a scalar struct.');end
model=profile.model;limit=profile.channel_count;
cmds=cell(0,3);
if isfield(s,'timebase_scale_s'),positive(s.timebase_scale_s);add(':TIMebase:SCALe',s.timebase_scale_s);end
if isfield(s,'timebase_position_s'),finite(s.timebase_position_s);add(':TIMebase:POSition',s.timebase_position_s);end
if isfield(s,'channels')
    seen=[];
    for index=1:numel(s.channels)
        c=s.channels(index);
        if ~isfield(c,'channel'),error('Waveform:ScopeSettings','Each channel row requires channel.');end
        validateattributes(c.channel,{'numeric'},{'scalar','integer','>=',1,'<=',limit});
        if ismember(c.channel,seen),error('Waveform:ScopeSettings','Duplicate channel setting.');end
        seen(end+1)=c.channel;prefix=sprintf(':CHANnel%d:',c.channel); %#ok<AGROW>
        if isfield(c,'display'),validateattributes(c.display,{'numeric','logical'},{'scalar','binary'});add([prefix 'DISPlay'],double(c.display));end
        if isfield(c,'scale_v'),positive(c.scale_v);add([prefix 'SCALe'],c.scale_v);end
        if isfield(c,'offset_v'),finite(c.offset_v);add([prefix 'OFFSet'],c.offset_v);end
        if isfield(c,'coupling')
            input=enum(c.coupling);allowed=profile.input_modes;
            if ~ismember(input,allowed),error('Waveform:ScopeSettings','%s input choices: %s. Coupling also selects impedance.',model,strjoin(allowed,', '));end
            add([prefix 'INPut'],input);
        end
    end
end
if isfield(s,'trigger')
    t=s.trigger;
    if ~all(isfield(t,{'source','slope','level_v','sweep'})),error('Waveform:ScopeSettings','Edge trigger requires source, slope, level_v, sweep.');end
    source=enum(t.source);token=regexp(source,'^CHAN(NEL)?([1-8])$','tokens','once');
    if strcmp(source,'AUX')
        % Infiniium Z/UXR/EXR use AUX for the auxiliary trigger input.
    elseif isempty(token) || str2double(source(end))>limit,error('Waveform:ScopeSettings','Trigger source must be a model channel or AUX.');end
    slope=enum(t.slope);if ~ismember(slope,{'POS','POSITIVE','NEG','NEGATIVE','EITH','EITHER'}),error('Waveform:ScopeSettings','Invalid edge slope.');end
    sweep=enum(t.sweep);if ~ismember(sweep,{'AUTO','TRIG','TRIGGERED'}),error('Waveform:ScopeSettings','Sweep must be AUTO or TRIGgered.');end
    finite(t.level_v);add(':TRIGger:MODE','EDGE');add(':TRIGger:EDGE:SOURce',source);add(':TRIGger:EDGE:SLOPe',slope);
    cmds(end+1,:)={sprintf(':TRIGger:LEVel %s,%.17g',source,t.level_v),[':TRIGger:LEVel? ' source],t.level_v};
    add(':TRIGger:SWEep',sweep);
    if isfield(t,'hysteresis')
        hysteresis=enum(t.hysteresis);
        if ~ismember(hysteresis,{'NORM','NORMAL','HSEN','HSENSITIVITY'})
            error('Waveform:ScopeSettings','Trigger hysteresis must be NORMal or HSENsitivity.');
        end
        add(':TRIGger:HYSTeresis',hysteresis);
    end
end
if isfield(s,'raw_acquisition')
    validateattributes(s.raw_acquisition,{'logical','numeric'},{'scalar','binary'});
    if s.raw_acquisition
        if ~all(isfield(s,{'sample_rate_hz','acquire_points'})),error('Waveform:ScopeSettings','RAW acquisition requires sample_rate_hz and acquire_points.');end
        positive(s.sample_rate_hz);
        if strcmpi(model,'DSOZ592A')
            maximum=80e9;
            if isfield(s,'channels') && numel(s.channels)==2 && ...
                    isequal(sort([s.channels.channel]),[1 2]) && all(isfield(s.channels,'display'))
                enabled=[s.channels([s.channels.display]).channel];
                if isequal(enabled,1),maximum=160e9;end
            end
            if s.sample_rate_hz>maximum
                error('Waveform:ScopeSettings','DSOZ592A active channels limit the sample rate to %.0f GSa/s.',maximum/1e9);
            end
        end
        autoPoints=(ischar(s.acquire_points) || isstring(s.acquire_points)) && strcmpi(s.acquire_points,'AUTO');
        if ~autoPoints,validateattributes(s.acquire_points,{'numeric'},{'scalar','integer','>=',128,'<=',profile.manual_points_limit});end
        add(':ACQuire:MODE','RTIMe');add(':ACQuire:INTerpolate',0);
        add(':ACQuire:SRATe',s.sample_rate_hz);
        add(':ACQuire:POINts:AUTO',double(autoPoints));
        if ~autoPoints,add(':ACQuire:POINts',s.acquire_points);end
        add(':WAVeform:FORMat','WORD');add(':WAVeform:BYTeorder','LSBFIRST');
    end
end
if isempty(cmds),error('Waveform:ScopeSettings','No supported settings supplied.');end
    function add(command,value)
        if isnumeric(value),argument=sprintf('%.17g',value);else,argument=value;end
        cmds(end+1,:)={[command ' ' argument],[command '?'],value};
    end
end
function positive(v),validateattributes(v,{'numeric'},{'scalar','finite','positive'});end
function finite(v),validateattributes(v,{'numeric'},{'scalar','finite'});end
function v=number(reply)
v=str2double(enum(reply));if ~isfinite(v),error('Waveform:ScopeReply','Expected finite numeric reply: %s',char(reply));end
end
function s=enum(reply)
s=upper(strtrim(char(reply)));s=regexprep(s,'^:[^\s]+\s+','');
end
function b=requireBit(reply,what)
b=number(reply);if ~ismember(b,[0 1]),error('Waveform:ScopeReply','Invalid %s reply.',what);end
end
function requireOne(reply,what)
if requireBit(reply,what)~=1,error('Waveform:ScopeReply','%s not confirmed.',what);end
end
function verify(reply,expected,command)
if isnumeric(expected)
    actual=number(reply);
    % These acquisition settings are selected from instrument-supported steps.
    % Return the final readback to the controller; enums and trigger settings
    % still require an exact acknowledgement.
    quantized=ismember(upper(command),{':ACQUIRE:SRATE?',':ACQUIRE:POINTS?',':TIMEBASE:SCALE?'});
    if quantized
        ok=actual>0;
        if strcmpi(command,':ACQuire:POINts?'),ok=ok && actual==fix(actual);end
    else
        ok=abs(actual-expected)<=max(1e-15,abs(expected)*1e-6);
    end
else
    actual=enum(reply);a=canonical(actual);b=canonical(expected);ok=strcmp(a,b);
end
if ~ok,error('Waveform:ScopeReadback','Setting readback mismatch for %s: requested %s, returned %s. Some settings may already have changed; query settings before proceeding.',command,string(expected),string(reply));end
end
function s=canonical(s)
s=enum(s);s=regexprep(s,'CHANNEL','CHAN');
switch s
    case {'POSITIVE','POS'},s='POS';case {'NEGATIVE','NEG'},s='NEG';
    case {'EITHER','EITH'},s='EITH';case {'TRIGGERED','TRIG'},s='TRIG';
    case {'DCFIFTY','DC50'},s='DC50';case 'ON',s='1';case 'OFF',s='0';
    case {'RTIM','RTIME'},s='RTIM';case {'LSBF','LSBFIRST'},s='LSBF';
    case {'NORMAL','NORM'},s='NORM';case {'HSENSITIVITY','HSEN'},s='HSEN';
end
end
function bytes=payload(block,maximum)
if ~isa(block,'uint8') || ~isvector(block) || numel(block)<3,error('Waveform:ScopeBlock','Expected uint8 definite IEEE block.');end
block=block(:);digits=double(block(2))-double('0');
if block(1)~=uint8('#') || digits<1 || digits>9 || numel(block)<2+digits,error('Waveform:ScopeBlock','Invalid IEEE block header.');end
nstr=char(block(3:2+digits).');if isempty(regexp(nstr,'^\d+$','once')),error('Waveform:ScopeBlock','Invalid block count.');end
count=str2double(nstr);last=2+digits+count;
if count>maximum || last>numel(block),error('Waveform:ScopeBlock','Oversized/incomplete screenshot block.');end
tail=block(last+1:end);
if ~(isempty(tail) || isequal(tail,uint8(10)) || isequal(tail,uint8([13;10]))),error('Waveform:ScopeBlock','Unexpected bytes following screenshot block.');end
bytes=block(3+digits:last);
end
function removeTemporary(path),if isfile(path),delete(path);end,end
