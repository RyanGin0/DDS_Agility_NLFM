function out=waveform_config_tools(action,path)
% Local H-model details used by the current GUI; no device access.
assert(strcmp(action,'model'),'DDSPanel:Tool','Only model inspection is supported.');
out=modelDetails(path);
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

function text=displayValue(value)
if ischar(value) || isstring(value),text=char(string(value));
elseif isnumeric(value) || islogical(value),text=mat2str(value,12);else,text=jsonencode(value);end
end
function hash=fileHash(path)
f=fopen(path,'rb');assert(f>=0);cleanup=onCleanup(@()fclose(f)); %#ok<NASGU>
hash=lower(sha256_hex_compat(fread(f,inf,'*uint8')));
end
