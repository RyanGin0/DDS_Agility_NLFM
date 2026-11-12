function [packet,report]=compile(cfg)
%COMPILE User MHz/us/degrees -> current schema3 waveform plan; no device connection.
if strcmp(cfg.mode,'AGILE')
    error('Waveform:RemovedMode','波形组捷变已移除，请使用多频点 CW 捷变频。');
end
if ~isfield(cfg,'compensation'),cfg.compensation=strcmp(cfg.mode,'LFM_QUALITY');end
if ~islogical(cfg.compensation) || ~isscalar(cfg.compensation)
    error('Waveform:Compensation','compensation must be a logical scalar');
end
if cfg.compensation && ~strcmp(cfg.mode,'LFM_QUALITY')
    error('Waveform:Compensation','NLFM_DEMO rejects compensation=true');
end
schema3=isfield(cfg,'schema') && cfg.schema==3;
assert(schema3,'Waveform:Schema','Current waveform generator requires schema3.');
if schema3
    if isfield(cfg,'mapping'),cfg.mapping=lfm_correction.validatePhaseReference(cfg.mapping);end
    for name={'stitch','quality'}
        if isfield(cfg,name{1}) && isfield(cfg.(name{1}),'mapping')
            cfg.(name{1}).mapping=lfm_correction.validatePhaseReference(cfg.(name{1}).mapping);
        end
    end
end
if isfield(cfg,'lab')
    if ~isstruct(cfg.lab) || ~isscalar(cfg.lab) || ~isfield(cfg.lab,'enabled')
        error('Waveform:Lab','lab must be a scalar struct with logical enabled');
    end
    validateattributes(cfg.lab.enabled,{'logical'},{'scalar'});
    if cfg.lab.enabled && ~schema3,error('Waveform:Schema3','Lab compact requires schema3');end
end
groups=struct('ch',cfg.ch);
for g=1:numel(groups)
    if ~schema3 && isfield(groups(g),'target') && ~isempty(groups(g).target)
        error('Waveform:Schema3','Per-group RF targets require schema3.');
    end
    for c=1:numel(groups(g).ch)
        p=groups(g).ch(c);
        if strcmp(p.kind,'NLFM')
            if isfield(p,'shape') && ~isempty(p.shape),shape=p.shape;else,shape=cfg.nlfm.shape;end
            if ~strcmp(shape,'quadratic'),error('Waveform:Shape','This version supports quadratic-frequency NLFM only.');end
        end
        if isfield(p,'phase_trim_deg') && ~isempty(p.phase_trim_deg)
            validateattributes(p.phase_trim_deg,{'numeric'},{'scalar','real','finite'});
            if ~schema3 && p.phase_trim_deg~=0,error('Waveform:Schema3','Nonzero RF phase_trim_deg requires schema3.');end
        end
    end
end
paths=radarlab.Paths.get();
if ~isfolder(paths.temporary_dir),[ok,message]=mkdir(paths.temporary_dir);assert(ok,'Waveform:TemporaryFolder','%s',message);end
folder=tempname(paths.temporary_dir);
[created,message]=mkdir(folder);
if ~created,error('Waveform:TemporaryFolder','Cannot create compiler folder: %s',message);end
cleanup=onCleanup(@()removeTemporary(folder)); %#ok<NASGU>
correction='';
if cfg.compensation
    if ~isfield(cfg,'quality') || ~all(isfield(cfg.quality,{'models','mapping','target','options'}))
        error('Waveform:Model','LFM_QUALITY defaults to compensation ON. Provide bound in-band cfg.quality models/mapping/target/options; never silently bypass.');
    end
    legacy=legacyConfig(cfg);
    baseline=struct('config',legacy);
    options=cfg.quality.options;options.compensation=true;
    options.manual_amplitude=[cfg.ch.amplitude];options.manual_phase_rad=[cfg.ch.phase_deg]*pi/180;
    [legacy,qualityReport]=lfm_correction.compileSampleAlignedPair(legacy,baseline,cfg,options);
    correction=fullfile(folder,'correction.bin');savebytes(correction,correction_image.pack_dpd_image(legacy));
end
% Measured models remain in MATLAB: non-quality modes never read them, and
% no H data is transmitted to or consumed by the Python base compiler.
wireCfg=cfg;
if schema3 && cfg.compensation
    % Carry declared mapping metadata, never H, so the cold report records
    % the same RF-to-DAC phase sign used by the MATLAB correction compiler.
    wireCfg.mapping=cfg.quality.mapping;
end
for name={'quality','scope','fpga','python','panel_metadata'},if isfield(wireCfg,name{1}),wireCfg=rmfield(wireCfg,name{1});end,end
input=fullfile(folder,'config.json');output=fullfile(folder,'plan.bin');
% Each I/O helper owns its handle in a separate function scope. Its cleanup
% therefore runs before the outer temporary-directory cleanup on errors.
savebytes(input,unicode2native(jsonencode(wireCfg),'UTF-8'));
% Keep user parameters in JSON and quote each process argument for its shell.
assert(schema3,'Waveform:Schema','Current waveform generator requires schema3.');
offlinePython=paths.python_executable;
assert(isfile(offlinePython),'Waveform:OfflinePython','Python runtime not found; check paths.json: %s',offlinePython);
commandArgs={offlinePython,'-I','-B',paths.python_compiler,input,output,'--python-source',paths.python_modules_dir};
if ~isempty(correction),commandArgs=[commandArgs,{'--correction',correction}];end
quoted=cellfun(@waveform.quoteCommandArgument,commandArgs,'UniformOutput',false);
command=[strjoin(quoted,' ') ' 2>&1'];
[code,console]=system(command);
if code~=0,error('Waveform:Config','Compiler rejected configuration: %s',console);end
if ~isfile(output) || ~isfile([output '.json'])
    error('Waveform:CompilerOutput','Compiler exited without the packet/report files: %s',console);
end
packet=readPacket(output);
try
    report=jsondecode(fileread([output '.json']));
catch failure
    error('Waveform:CompilerOutput','Cannot read compiler report: %s',failure.message);
end
if cfg.compensation,report.quality=qualityReport;end
end
function legacy=legacyConfig(cfg)
if isfield(cfg,'schema') && cfg.schema==3
    % The old numeric model uses word granularity and ordered slots. Give it
    % an isolated contiguous baseline; the current compiler resolves fine/overlap timing
    % against the same raw F/K samples afterwards, without changing goldens.
    legacy=struct('transaction_id',uint32(1),'pri_max',sum(ceil([cfg.ch.width_us]*400))-1,'dpd_enable',0,'lut_format',1);
    start=0;
    for c=1:2
        p=cfg.ch(c);samples=round(p.width_us*6400);w=ceil(samples/16);
        if ~ismember(string(p.kind),["CW","LFM"]),error('Waveform:Kind','Quality requires LFM/CW');end
        k=(p.stop_MHz-p.start_MHz)*1e6/(samples/6.4e9)*2^48/(2*6.4e9^2);
        if k<-2^31 || k>2^31-1,error('Waveform:Slope','Signed K overflow');end
        legacy.(sprintf('ch%d',c-1))=struct('start_word',start,'length_words',w,'f_cw',mod(round(p.start_MHz*1e6/6.4e9*2^32),2^32), ...
            'k_cw',mod(round(k),2^32),'lut_hold_cycles',w,'lut_length',1,'lut_entries',uint32(hex2dec('FFFF0000')));
        start=start+w;
    end
    legacy=correction_image.validate_config(legacy);return
end
end
function savebytes(path,data)
f=fopen(path,'wb');
if f<0,error('Waveform:CompilerInput','Cannot create compiler input: %s',path);end
closeFile=onCleanup(@()fclose(f)); %#ok<NASGU>
written=fwrite(f,data,'uint8');
[message,number]=ferror(f);
if written~=numel(data) || number~=0
    error('Waveform:CompilerInput','Incomplete compiler input write (%d/%d bytes): %s',written,numel(data),message);
end
end
function packet=readPacket(path)
information=dir(path);
if numel(information)~=1 || information.isdir || information.bytes==0
    error('Waveform:CompilerOutput','Compiler returned a missing or empty packet.');
end
expected=information.bytes;
f=fopen(path,'rb');
if f<0,error('Waveform:CompilerOutput','Cannot open compiled packet: %s',path);end
closeFile=onCleanup(@()fclose(f)); %#ok<NASGU>
% Do not use an unbounded read and interpret normal EOF as an I/O failure.
[packet,count]=fread(f,expected,'*uint8');
[message,number]=ferror(f);
if count~=expected
    error('Waveform:CompilerOutput','Incomplete compiled packet read (%d/%d bytes): %s',count,expected,message);
end
if number~=0 && ~feof(f)
    error('Waveform:CompilerOutput','Cannot read compiled packet: %s',message);
end
end
function removeTemporary(folder)
% Only this function's fresh temporary folder is owned and removed.
if exist(folder,'dir'),rmdir(folder,'s');end
end
