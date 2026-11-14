function out=scope(cfg,operation)
%SCOPE Infiniium identity, explicit setup/single acquisition and data export.
% connect/capture remain read-only except temporary waveform source selection.
% settings/apply/single/screenshot dispatch to scopeControl. Never reset/autoscale.
% capture restores waveform source and temporarily selects WORD for ASCII transfer. BYTE/WORD RAW records
% use the Infiniium preamble (format 1/2, type 1), not InfiniiVision codes.
% https://www.keysight.com/us/en/assets/9018-07141/programming-guides/9018-07141.pdf
% Inject scope.transport.query/queryBinary/write to exercise the same decoder.
arguments
    cfg (1,1) struct
    operation {mustBeMember(operation,{'connect','capture','errors','settings','apply','single','screenshot'})}='connect'
end
p=cfg.scope;
profile=waveform.scopeProfile(p);
model=profile.model;limit=profile.channel_count;bandwidth=profile.nominal_bandwidth_hz;
if ~isfield(p,'timeout_s'),p.timeout_s=10;end
if ~isfield(p,'max_block_bytes'),p.max_block_bytes=256*1024*1024;end
validateattributes(p.timeout_s,{'numeric'},{'scalar','finite','positive'});
validateattributes(p.max_block_bytes,{'numeric'},{'scalar','integer','positive','<=',2^31-1});
if strcmp(operation,'capture')
    if ~isfield(p,'channels'),p.channels=unique([profile.signal_channel min(2,limit)],'stable');end
    validateattributes(p.channels,{'numeric'},{'vector','integer','>=',1,'<=',limit});
    if numel(unique(p.channels))~=numel(p.channels),error('Waveform:ScopeChannel','Channels must be distinct.');end
    assert(ismember(profile.signal_channel,p.channels),'Waveform:ScopeChannel', ...
        'Capture channels must include the configured signal channel.');
    if ~isfield(p,'output_file') || isempty(p.output_file),error('Waveform:CaptureOutput','Explicit scope.output_file required to retain raw acquisition.');end
    if isfile(p.output_file),error('Waveform:CaptureOutput','Refuse to overwrite existing acquisition.');end
end
if isfield(p,'transport')
    io=p.transport;
else
    if ~isfield(p,'port'),p.port=5025;end
    client=tcpclient(p.host,p.port,'Timeout',p.timeout_s,'ConnectTimeout',p.timeout_s);
    configureTerminator(client,'LF');
    io=struct('query',@query,'queryBinary',@queryBinary,'write',@(s) writeline(client,s));
end
started=tic;
id=strtrim(char(io.query('*IDN?')));parts=strsplit(id,',');
if numel(parts)<2 || ~strcmpi(strtrim(parts{2}),model),error('Waveform:ScopeIdentity','Unexpected scope: %s',id);end
if isfield(p,'expected_serial') && (numel(parts)<3 || ~strcmp(strtrim(parts{3}),char(p.expected_serial)))
    error('Waveform:ScopeIdentity','Scope serial does not match the selected instrument.');
end
reply=io.query(':SYSTem:ERRor?');waveform.scopeErrors(reply);
out=struct('operation',operation,'profile',model,'identity',id,'nominal_bandwidth_hz',bandwidth, ...
    'signal_channel',profile.signal_channel,'driver',profile.driver, ...
    'scope_error_reply',char(reply),'hardware_or_rf_acceptance',false,'host_elapsed_s',toc(started));
if ismember(operation,{'settings','apply','single','screenshot'})
    detail=waveform.scopeControl(io,p,operation,model,limit);
    names=fieldnames(detail);for k=1:numel(names),out.(names{k})=detail.(names{k});end
    out.host_elapsed_s=toc(started);return;
end
if ~strcmp(operation,'capture'),return;end
if ~all(isfield(io,{'write','queryBinary'})),error('Waveform:ScopeTransport','Capture requires queryBinary and write callbacks.');end
source=strtrim(char(io.query(':WAVeform:SOURce?')));
if isempty(regexp(source,'^(CHANnel|CHAN|CH)[1-8]$','once','ignorecase'))
    error('Waveform:ScopeSource','Select a channel waveform source before raw capture.');
end
originalFormat=upper(strtrim(char(io.query(':WAVeform:FORMat?'))));
assert(ismember(originalFormat,{'ASC','ASCII','BYTE','WORD'}),'Waveform:ScopeFormat','示波器传输格式无法识别：%s',originalFormat);
restoration=containers.Map({'done'},{false});
restore=onCleanup(@() restoreSource(io,source,originalFormat,restoration));
if ismember(originalFormat,{'ASC','ASCII'}),io.write(':WAVeform:FORMat WORD');end
if usejava('jvm')
    out.capture_id=char(java.util.UUID.randomUUID());
else
    % R2026b can run without a JVM; a fresh timestamped local identifier is
    % sufficient for this host-side capture record.
    out.capture_id=['capture-' char(datetime('now','Format','yyyyMMdd''T''HHmmssSSS'))];
end
out.evidence_kind='measured';
if isfield(p,'transport'),out.evidence_kind='mock';end
out.utc=char(datetime('now','TimeZone','UTC','Format','yyyy-MM-dd''T''HH:mm:ss.SSS''Z'''));
out.original_source=source;out.original_transfer_format=originalFormat;
out.transfer_format_changed=ismember(originalFormat,{'ASC','ASCII'});
out.settings=struct('sample_rate_reply',char(io.query(':ACQuire:SRATe?')), ...
    'acquire_points_reply',char(io.query(':ACQuire:POINts?')), ...
    'timebase_scale_reply',char(io.query(':TIMebase:SCALe?')), ...
    'trigger_sweep_reply',char(io.query(':TRIGger:SWEep?')));
out.channels={};out.unavailable_channels=struct('channel',{},'reason',{},'preamble',{},'error_reply',{});
optional=[];if isfield(p,'optional_channels'),optional=p.optional_channels;end
assert(~ismember(profile.signal_channel,optional),'Waveform:ScopeChannel', ...
    'The configured signal channel is required for waveform capture.');
for k=1:numel(p.channels)
    io.write(sprintf(':WAVeform:SOURce CHANnel%d',p.channels(k)));
    preamble=char(io.query(':WAVeform:PREamble?'));
    fields=strsplit(strtrim(preamble),',');
    % Infiniium may return a shortened, zero-point preamble for a channel
    % enabled after the retained acquisition. Never decode this as real data.
    if numel(fields)>=3 && isfinite(str2double(fields{3})) && str2double(fields{3})==0
        noDataReply=char(io.query(':SYSTem:ERRor?'));
        errorParts=strsplit(strtrim(noDataReply),',');errorCode=str2double(errorParts{1});
        if ~ismember(errorCode,[0 41]),waveform.scopeErrors(noDataReply);end
        if ismember(p.channels(k),optional)
            out.unavailable_channels(end+1)=struct('channel',p.channels(k), ...
                'reason','No waveform points in current instrument record', ...
                'preamble',preamble,'error_reply',noDataReply);
            continue
        end
        error('Waveform:ScopeNoData','CH%d没有有效采集点。请在示波器完成该通道的采集后重试；软件不会用历史数据替代。',p.channels(k));
    end
    if numel(fields)<24,error('Waveform:ScopePreamble','CH%d波形元数据不完整：收到%d个字段，需要完整Infiniium preamble。原始回复：%s',p.channels(k),numel(fields),preamble);end
    v=cellfun(@str2double,fields(1:10));
    if any(~isfinite(v)) || ~ismember(v(1),[1 2]) || v(2)~=1 || v(3)<1 || fix(v(3))~=v(3) || v(5)<=0 || v(8)<=0
        error('Waveform:ScopePreamble','需要 RAW BYTE/WORD 原始采集。当前 preamble format=%g、type=%g；若 type=6，请在示波器关闭采集插值（ACQuire:INTerpolate OFF）后重新采集。',v(1),v(2));
    end
    if v(3)*v(1)>p.max_block_bytes,error('Waveform:ScopeBlock','Preamble exceeds the configured raw transfer bound.');end
    order=upper(strtrim(char(io.query(':WAVeform:BYTeorder?'))));
    if strcmp(order,'LSBF'),order='LSBFIRST';elseif strcmp(order,'MSBF'),order='MSBFIRST';end
    if ~ismember(order,{'LSBFIRST','MSBFIRST'}),error('Waveform:ScopeByteOrder','Unrecognized byte order.');end
    block=io.queryBinary(':WAVeform:DATA?');payload=decodeBlock(block,p.max_block_bytes);
    bytesPerSample=v(1);
    if numel(payload)~=v(3)*bytesPerSample,error('Waveform:ScopeLength','Raw byte length disagrees with preamble; do not pad or truncate.');end
    if v(1)==1
        raw=typecast(payload(:),'int8');
    else
        raw=typecast(payload(:),'int16');
        [~,~,machineOrder]=computer;
        if (machineOrder=='L' && strcmp(order,'MSBFIRST')) || (machineOrder=='B' && strcmp(order,'LSBFIRST')),raw=swapbytes(raw);end
    end
    time_s=((0:numel(raw)-1).'-v(7))*v(5)+v(6);
    voltage_v=(double(raw(:))-v(10))*v(8)+v(9);
    out.channels{end+1}=struct('channel',p.channels(k),'preamble',preamble,'byte_order',order, ...
        'ieee_block',block(:),'raw_bytes',payload,'raw_codes',raw(:), ...
        'time_s',time_s,'voltage_v',voltage_v,'sample_valid',true(size(raw(:))), ...
        'points',v(3),'axis_interval_s',v(5));
end
waveform.scopeErrors(io.query(':SYSTem:ERRor?'));
restoreSource(io,source,originalFormat,restoration);clear restore; % Propagate errors before archiving.
out.host_elapsed_s=toc(started);
out.cross_channel_record_synchronization_verified=false;
out.output_file=char(p.output_file);
capture=out;save(out.output_file,'capture','-v7.3');

    function response=query(command)
        writeline(client,command);response=char(readline(client));
    end
    function bytes=queryBinary(command)
        writeline(client,command);begin=tic;
        bytes=waveform.readIeeeBlock(@(count)exact(count,begin),p.max_block_bytes);
    end
    function bytes=exact(count,begin)
        bytes=zeros(count,1,'uint8');offset=1;
        while offset<=count
            if toc(begin)>=p.timeout_s,error('Waveform:ScopeTimeout','Scope binary read timed out; raw record incomplete.');end
            n=min(count-offset+1,double(client.NumBytesAvailable));
            if n==0,pause(0.001);continue;end
            bytes(offset:offset+n-1)=read(client,n,'uint8');offset=offset+n;
        end
    end
end

function restoreSource(io,source,originalFormat,state)
% Captured handle state survives error unwinding of MATLAB nested workspaces.
if state('done'),return;end
% A persistent client retires its socket after a partial/failed response.
% Do not issue cleanup writes on that closed stream or obscure the first error.
if isfield(io,'isOpen') && ~io.isOpen(),return;end
io.write([':WAVeform:SOURce ' source]);
if ismember(originalFormat,{'ASC','ASCII'}),io.write([':WAVeform:FORMat ' originalFormat]);end
state('done')=true; %#ok<NASGU> Mutation of the captured containers.Map handle.
end

function payload=decodeBlock(block,maximum)
if ~isa(block,'uint8') || ~isvector(block) || numel(block)<3,error('Waveform:ScopeBlock','Expected exact uint8 IEEE block bytes.');end
block=block(:);digits=double(block(2))-double('0');
if block(1)~=uint8('#') || digits<1 || digits>9 || numel(block)<2+digits,error('Waveform:ScopeBlock','Require definite IEEE block.');end
nstr=char(block(3:2+digits).');
if isempty(regexp(nstr,'^\d+$','once')),error('Waveform:ScopeBlock','Invalid IEEE block length.');end
count=str2double(nstr);last=2+digits+count;
if count>maximum || last>numel(block),error('Waveform:ScopeBlock','Oversized or incomplete IEEE block.');end
tail=block(last+1:end);
if ~(isempty(tail) || isequal(tail,uint8(10)) || isequal(tail,uint8([13;10]))),error('Waveform:ScopeBlock','Unexpected bytes after binary block.');end
payload=block(3+digits:last);
end
