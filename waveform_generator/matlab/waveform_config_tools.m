function out=waveform_config_tools(action,varargin)
%DDS_CONTROL_TOOLS Local config persistence, comparison, timing and archiving.
% No network/device access. Report unknown information as unknown.
switch char(action)
    case 'save'
        settings=varargin{1};path=char(varargin{2});
        config=struct('schema','DDS-PANEL-CONFIG-2','saved_utc',utc(),'settings',settings);
        config.settings.channels=rowsToStruct(settings.channels);
        [~,~,ext]=fileparts(path);
        if strcmpi(ext,'.json'),writeJson(path,config);else,save(path,'config','-v7');end
        out=path;
    case 'load'
        path=char(varargin{1});[~,~,ext]=fileparts(path);
        if strcmpi(ext,'.json'),data=jsondecode(fileread(path));
        else,tmp=load(path,'config');assert(isfield(tmp,'config'),'DDSPanel:ConfigFile','文件缺少 config。');data=tmp.config;end
        assert(isstruct(data) && isscalar(data) && isfield(data,'schema') && ...
            strcmp(data.schema,'DDS-PANEL-CONFIG-2') && isfield(data,'settings'), ...
            'DDSPanel:ConfigFile','不支持此配置文件版本。');
        out=waveform_config('defaults',data.settings.experiment);
        fields=fieldnames(out);
        for i=1:numel(fields)
            if isfield(data.settings,fields{i}),out.(fields{i})=data.settings.(fields{i});end
        end
        if isfield(data.settings,'cw_sequence')
            previewCfg=struct('cw_sequence',data.settings.cw_sequence);
            cw_hop_control('preview',previewCfg);
            out.cw_sequence=data.settings.cw_sequence;
        end
        % Optional dual-LO profile fields must survive save/load intact.
        for field={'global_nlfm_duration_us','scope_timeout_s'}
            key=field{1};
            if isfield(data.settings,key)
                value=data.settings.(key);
                validateattributes(value,{'numeric'},{'scalar','real','finite','positive'});
                if strcmp(key,'global_nlfm_duration_us'),assert(value<=500,'DDSPanel:ConfigFile','NLFM total duration must not exceed 500 us.');end
                out.(key)=value;
            end
        end
        if isfield(data.settings,'global_nlfm_rf_mapping')
            m=data.settings.global_nlfm_rf_mapping;
            assert(isstruct(m) && isscalar(m) && all(isfield(m,{'lo_hz','start_hz','stop_hz','seam_hz'})), ...
                'DDSPanel:ConfigFile','Invalid dual-LO RF mapping.');
            validateattributes(m.lo_hz,{'numeric'},{'numel',2,'real','finite','positive'});
            m.lo_hz=reshape(m.lo_hz,1,2);
            for key={'start_hz','stop_hz','seam_hz'}
                validateattributes(m.(key{1}),{'numeric'},{'scalar','real','finite','positive'});
            end
            assert(m.start_hz<m.seam_hz && m.seam_hz<m.stop_hz,'DDSPanel:ConfigFile','RF seam must lie within the sweep.');
            out.global_nlfm_rf_mapping=m;
        end
        out.channels=structToRows(data.settings.channels,2);
        % Validate widget domains before applying any loaded value to the UI.
        for field={'pri_us','fpga_port'}
            validateattributes(out.(field{1}),{'numeric'},{'scalar','real','finite','positive'});
        end
        for field={'stitch_enabled','compensation_enabled'}
            assert(islogical(out.(field{1})) && isscalar(out.(field{1})),'DDSPanel:ConfigFile','开关须为 logical。');
        end
        assert(ismember(out.scope_model,{'EXR258A','UXR0134A'}),'DDSPanel:ConfigFile','不支持此示波器型号。');
        limit=8;if strcmp(out.scope_model,'UXR0134A'),limit=4;end
        out.scope_channels=reshape(out.scope_channels,1,[]);
        validateattributes(out.scope_channels,{'numeric'},{'integer','>=',1,'<=',limit});
        q=out.scope_settings;
        validateattributes(q.timebase_scale_s,{'numeric'},{'scalar','real','finite','positive'});
        validateattributes(q.timebase_position_s,{'numeric'},{'scalar','real','finite'});
        assert(ismember(q.trigger.slope,{'POSitive','NEGative','EITHer'}) && ...
            ismember(q.trigger.sweep,{'TRIGgered','AUTO'}),'DDSPanel:ConfigFile','触发设置不合法。');
        sources=[arrayfun(@(c)sprintf('CHANnel%d',c),1:limit,'UniformOutput',false),{'AUX'}];
        assert(ismember(q.trigger.source,sources),'DDSPanel:ConfigFile','触发源不合法。');
        validateattributes(q.trigger.level_v,{'numeric'},{'scalar','real','finite'});
        for c=1:numel(q.channels)
            p=q.channels(c);validateattributes(p.channel,{'numeric'},{'scalar','integer','>=',1,'<=',limit});
            validateattributes(p.scale_v,{'numeric'},{'scalar','real','finite','positive'});
            validateattributes(p.offset_v,{'numeric'},{'scalar','real','finite'});
            assert(islogical(p.display) && isscalar(p.display) && ismember(p.coupling,{'DC','AC','DC50'}), ...
                'DDSPanel:ConfigFile','示波器通道设置不合法。');
            if limit==4,assert(strcmp(p.coupling,'DC50'),'DDSPanel:ConfigFile','UXR 仅支持 DC50。');end
        end
    case 'compare'
        out=compareSettings(varargin{1},varargin{2});
    case 'timing'
        source='UNVERIFIED';if numel(varargin)>1,source=char(varargin{2});end
        out=timing(varargin{1},source);
    case 'model'
        out=modelDetails(varargin{1});
    case 'status'
        out=statusView(varargin{:});
    case 'export'
        out=exportBundle(varargin{1},char(varargin{2}));
    otherwise,error('DDSPanel:Tool','Unknown local operation.');
end
end

function row=statusView(st,cfg,endpoint,received)
% Only generation-matched active output can label actual channel enables.
channel='未出波；使能见预装参数';
if st.effective && isfield(st,'first_valid_lane')
    en=st.first_valid_lane~=intmax('uint32');channel=sprintf('CH0=%d CH1=%d',en(1),en(2));
end
if ~st.preloaded,channel='未预装 / 信息未知';end
row={endpoint,received,yesNo(st.preloaded),yesNo(st.effective), ...
    sprintf('通道配置 ID=%u/%u',st.active_channel0_id,st.active_channel1_id),sprintf('FAULT=%d / %s',st.hardware_fault,channel)};
end
function text=yesNo(value)
if value,text='是';else,text='否';end
end

function rows=compareSettings(s,loaded)
current=settingValues(s);known=cfgValues(loaded);keys=fieldnames(current);
rows=cell(numel(keys),4);
for i=1:numel(keys)
    key=keys{i};a=displayValue(current.(key));b='未知 / 本会话无确认记录';same='未知';
    if isfield(known,key)
        b=displayValue(known.(key));same='不同';
        if isequaln(current.(key),known.(key)),same='一致';end
    end
    rows(i,:)={strrep(key,'_',' '),a,b,same};
end
end

function data=settingValues(s)
data=struct('mode',modeName(s.experiment),'PRI_us',s.pri_us, ...
    'compensation',s.compensation_enabled && strcmp(s.experiment,'lfm'), ...
    'stitch',s.stitch_enabled && strcmp(s.experiment,'lfm'));
rows=s.channels;
names={'kind','start_MHz','stop_MHz','width_us','delay_us','amplitude','phase_deg','advance_ps','phase_trim_deg','nyquist','enabled'};
for i=1:size(rows,1)
    for j=1:min(numel(names),size(rows,2))
        data.(sprintf('group%d_CH%d_%s',ceil(i/2),mod(i-1,2),names{j}))=rows{i,j};
    end
end
if data.stitch || data.compensation
    data.global_start_MHz=s.stitch_start_mhz;data.global_stop_MHz=s.stitch_stop_mhz;
end
if data.compensation
    data.model_file=char(s.quality_file);data.model_sha256='文件不可用';
    if isfile(s.quality_file),data.model_sha256=fileHash(s.quality_file);end
end
end

function data=cfgValues(cfg)
data=struct;if isempty(cfg),return,end
data.mode=char(cfg.mode);data.PRI_us=cfg.pri_us;data.compensation=cfg.compensation;
data.stitch=isfield(cfg,'stitch') && cfg.stitch.enabled;
groups=struct('ch',cfg.ch);
for g=1:numel(groups)
    for c=1:2
        p=groups(g).ch(c);if ~isfield(p,'enabled'),p.enabled=true;end
        names={'kind','start_MHz','stop_MHz','width_us','delay_us','amplitude','phase_deg','advance_ps','phase_trim_deg','enabled'};
        for k=1:numel(names)
            if isfield(p,names{k}),data.(sprintf('group%d_CH%d_%s',g,c-1,names{k}))=p.(names{k});end
        end
        data.(sprintf('group%d_CH%d_nyquist',g,c-1))=cfg.dac.nyquist(c);
    end
end
if data.stitch,target=cfg.stitch.target;
elseif data.compensation,target=cfg.quality.target;else,target=[];end
if ~isempty(target),data.global_start_MHz=target.start_hz/1e6;data.global_stop_MHz=target.stop_hz/1e6;end
if isfield(cfg,'panel_metadata')
    data.model_file=cfg.panel_metadata.model_file;
    if isfield(cfg.panel_metadata,'model_sha256'),data.model_sha256=cfg.panel_metadata.model_sha256;end
end
end

function result=timing(s,source)
result=struct('utc',utc(),'source',source,'valid',false,'reason','没有完整触发记录', ...
    'operation_id','','boot_epoch','','first_new_cycle','','last_old_cycle','', ...
    'accept_to_output_ns',NaN,'sync_edge_to_output_ns',NaN,'old_word_to_new_word_ns',NaN, ...
    'sample_gap_ns',NaN,'rf_delay_ns',NaN,'clock_resolution_ns',2.5,'external_record_valid',false, ...
    'first_valid_lane',[],'enabled_channels',[],'accepted_count',[],'rejected_count',[]);
required={'timing_valid','timing_operation_id','hardware_operation_id','first_new_operation_id', ...
    'first_new_cycle','last_old_cycle','accept_cycle','synchronized_trigger_cycle'};
if ~all(isfield(s,required)),return,end
result.operation_id=sprintf('%u',s.timing_operation_id);
if isfield(s,'boot_epoch'),result.boot_epoch=sprintf('%u',s.boot_epoch);end
result.first_new_cycle=sprintf('%u',s.first_new_cycle);result.last_old_cycle=sprintf('%u',s.last_old_cycle);
if isfield(s,'first_valid_lane')
    result.first_valid_lane=s.first_valid_lane;
    result.enabled_channels=s.first_valid_lane~=intmax('uint32');
end
if isfield(s,'accepted_external_count'),result.accepted_count=s.accepted_external_count;end
if isfield(s,'rejected_external_count'),result.rejected_count=s.rejected_external_count;end
if ~s.timing_valid || s.timing_operation_id==0 || s.timing_operation_id~=s.hardware_operation_id || ...
        s.timing_operation_id~=s.first_new_operation_id
    result.reason='记录失效：FAULT、尚未完成或操作身份不匹配';return
end
if ~isa(s.first_new_cycle,'uint64') || ~isa(s.accept_cycle,'uint64') || ~isa(s.last_old_cycle,'uint64') || ...
        s.first_new_cycle<s.accept_cycle || s.first_new_cycle<s.last_old_cycle
    result.reason='计数器类型或时间顺序不合法';return
end
result.valid=true;result.reason='有效数字字边界记录；模拟 RF 和精确末样点间隔未测量';
result.accept_to_output_ns=double(s.first_new_cycle-s.accept_cycle)*2.5;
if s.last_old_cycle~=0,result.old_word_to_new_word_ns=double(s.first_new_cycle-s.last_old_cycle)*2.5;end
if isa(s.synchronized_trigger_cycle,'uint64') && s.synchronized_trigger_cycle~=0 && ...
        s.synchronized_trigger_cycle==s.accept_cycle && isfield(s,'armed_operation_id') && ...
        s.armed_operation_id==s.timing_operation_id
    result.external_record_valid=true;
    result.sync_edge_to_output_ns=double(s.first_new_cycle-s.synchronized_trigger_cycle)*2.5;
end
end

function rows=modelDetails(path)
rows={'模型文件',char(path)};
if isempty(path) || ~isfile(path),rows(end+1,:)={'状态','未选择 / 文件不存在'};return,end
tmp=load(path);
if isfield(tmp,'quality'),q=tmp.quality;
elseif isfield(tmp,'cfg') && isfield(tmp.cfg,'quality'),q=tmp.cfg.quality;
else,error('DDSPanel:Model','MAT 文件没有 quality 或 cfg.quality。');end
assert(all(isfield(q,{'mapping','models','options'})),'DDSPanel:Model','模型配置不完整。');
rows(end+1,:)={'SHA256',fileHash(path)};
rows(end+1,:)={'参考面',q.mapping.reference_plane};rows(end+1,:)={'链路 ID',q.mapping.link_id};
if isfield(q.mapping,'phase_reference'),rows(end+1,:)={'相位参考',q.mapping.phase_reference};end
for c=1:numel(q.models)
    model=q.models{c};p=q.mapping.ch(c);prefix=sprintf('CH%d ',c-1);
    rows(end+1,:)={[prefix '有效频带 MHz'],displayValue(model.metadata.valid_band_hz/1e6)};
    rows(end+1,:)={[prefix '校准 ID'],model.metadata.calibration_id};
    rows(end+1,:)={[prefix '端口 / Nyquist'],sprintf('%s / %d',p.physical_port,p.nyquist_zone)};
    rows(end+1,:)={[prefix 'RF偏置 MHz / 相位符号'],sprintf('%.9g / %d',p.rf_offset_hz/1e6,p.phase_sign)};
    rows(end+1,:)={[prefix '模型幅度范围'],displayValue([min(abs(model.response)),max(abs(model.response))])};
    for field={'evidence_kind','dac_current_requested_ua','input_amplitude','pulse_width_us','limitations'}
        if isfield(model.metadata,field{1}),rows(end+1,:)={[prefix field{1}],displayValue(model.metadata.(field{1}))};end
    end
end
for field={'delay_model_policy','hold_cycles','phase_trim_rad','delay_phase_trim_s','delay_anchor_hz'}
    if isfield(q.options,field{1}),rows(end+1,:)={field{1},displayValue(q.options.(field{1}))};end
end
rows(end+1,:)={'注意','此处展示模型声明；不是重新测量，也不证明模型已预装或生效。'};
end

function result=exportBundle(bundle,folder)
assert(~isfolder(folder) && ~isfile(folder),'DDSPanel:Export','导出目录已存在，请选择新的名称。');
mkdir(folder);files={};
bundle.export_utc=utc();bundle.schema='DDS-EXPERIMENT-RESULT-2';
bundle.hardware_or_rf_acceptance=false;
save(fullfile(folder,'experiment.mat'),'bundle','-v7.3');files{end+1}='experiment.mat';
waveform_config_tools('save',bundle.settings,fullfile(folder,'configuration.json'));files{end+1}='configuration.json';
rows=compareSettings(bundle.settings,bundle.loaded_cfg);
writetable(cell2table(rows,'VariableNames',{'Parameter','Edited','ConfirmedLoaded','Comparison'}), ...
    fullfile(folder,'parameter_comparison.csv'));files{end+1}='parameter_comparison.csv';
if isfield(bundle,'timings') && ~isempty(bundle.timings)
    items=bundle.timings;
    % Preserve uint64 counters as exact decimal text in JSON/CSV.
    writeJson(fullfile(folder,'agility_results.json'),items);files{end+1}='agility_results.json';
    rows=cell(numel(items),9);
    for k=1:numel(items)
        t=items(k);rows(k,:)={t.utc,t.source,t.operation_id,t.valid,t.accept_to_output_ns, ...
            t.sync_edge_to_output_ns,t.old_word_to_new_word_ns,t.sample_gap_ns,t.reason};
    end
    writetable(cell2table(rows,'VariableNames',{'UTC','Source','Operation','Valid','AcceptToWord_ns', ...
        'SyncEdgeToWord_ns','OldWordToNewWord_ns','SampleGap_ns','Reason'}),fullfile(folder,'agility_results.csv'));
    files{end+1}='agility_results.csv';
end
if isfield(bundle,'log'),writeText(fullfile(folder,'operations.txt'),strjoin(string(bundle.log),newline));files{end+1}='operations.txt';end
attachments=struct('original',{},'archived',{},'sha256',{});
if isfield(bundle,'attachments')
    mkdir(fullfile(folder,'instrument'));
    for i=1:numel(bundle.attachments)
        source=char(bundle.attachments{i});if ~isfile(source),continue,end
        [~,name,ext]=fileparts(source);dest=sprintf('%02d_%s%s',i,name,ext);
        copyfile(source,fullfile(folder,'instrument',dest));
        attachments(end+1)=struct('original',source,'archived',['instrument/' dest],'sha256',fileHash(source)); %#ok<AGROW>
    end
end
if isfield(bundle.settings,'quality_file') && isfile(bundle.settings.quality_file)
    source=char(bundle.settings.quality_file);mkdir(fullfile(folder,'inputs'));
    copyfile(source,fullfile(folder,'inputs','selected_H_model.mat'));
    attachments(end+1)=struct('original',source,'archived','inputs/selected_H_model.mat','sha256',fileHash(source));
end
records=struct('path',{},'sha256',{},'bytes',{});
for i=1:numel(files)
    path=fullfile(folder,files{i});info=dir(path);
    records(i)=struct('path',files{i},'sha256',fileHash(path),'bytes',info.bytes);
end
manifest=struct('schema',bundle.schema,'utc',bundle.export_utc,'status','EXPORTED', ...
    'evidence_note','本地配置不是设备生效证明；FPGA数字时间不是模拟RF测量；MOCK数据不可作为板测。', ...
    'files',{files},'file_records',records,'attachments',attachments);
writeJson(fullfile(folder,'manifest.json'),manifest);
result=struct('folder',folder,'manifest',manifest);
end

function list=rowsToStruct(rows)
names={'kind','start_MHz','stop_MHz','width_us','delay_us','amplitude','phase_deg','advance_ps','phase_trim_deg','nyquist','enabled'};
list=repmat(struct,1,size(rows,1));
for i=1:size(rows,1)
    for j=1:numel(names)
        if j<=size(rows,2),list(i).(names{j})=rows{i,j};else,list(i).enabled=true;end
    end
end
end
function rows=structToRows(list,count)
assert(isstruct(list) && numel(list)==count,'DDSPanel:ConfigFile','通道数不匹配。');
names={'kind','start_MHz','stop_MHz','width_us','delay_us','amplitude','phase_deg','advance_ps','phase_trim_deg','nyquist','enabled'};
rows=cell(count,numel(names));
for i=1:count
    for j=1:numel(names)
        assert(isfield(list(i),names{j}),'DDSPanel:ConfigFile','配置字段缺失。');rows{i,j}=list(i).(names{j});
    end
    assert(islogical(rows{i,11}) && isscalar(rows{i,11}),'DDSPanel:ConfigFile','使能须为 logical。');
end
end
function name=modeName(experiment)
names=struct('nlfm','NLFM_DEMO','lfm','LFM_QUALITY');name=names.(char(experiment));
end
function text=displayValue(value)
if ischar(value) || isstring(value),text=char(string(value));
elseif isnumeric(value) || islogical(value),text=mat2str(value,12);else,text=jsonencode(value);end
end
function text=utc
text=char(datetime('now','TimeZone','UTC','Format','yyyy-MM-dd''T''HH:mm:ss.SSS''Z'''));
end
function hash=fileHash(path)
f=fopen(path,'rb');assert(f>=0);cleanup=onCleanup(@()fclose(f)); %#ok<NASGU>
hash=lower(sha256_hex_compat(fread(f,inf,'*uint8')));
end
function writeJson(path,value)
writeText(path,jsonencode(value,PrettyPrint=true));
end
function writeText(path,text)
f=fopen(path,'w','n','UTF-8');assert(f>=0);cleanup=onCleanup(@()fclose(f)); %#ok<NASGU>
fprintf(f,'%s\n',text);
end
