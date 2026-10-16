function p=waveform_control_state(settings,previewCfg,loadedCfg,status,uncertain,busy)
% Local UI policy. Never opens a connection or substitutes for firmware checks.
p=struct('preview_matches',matches(settings,previewCfg),'loaded_matches',matches(settings,loadedCfg), ...
    'load',false,'start',false, ...
    'device','未连接 / 未查询','output','输出未知','draft','待预览','next','编辑参数后，点击“1 预览波形”。');
if p.preview_matches,p.draft='已预览';end
known=isstruct(status) && isscalar(status) && all(isfield(status,{'preloaded','effective','armed','hardware_fault'}));
ready=known && status.preloaded && ~status.hardware_fault && ~isempty(loadedCfg);
running=known && status.effective && ~status.hardware_fault;
switchBusy=known && isfield(status,'run_state') && status.run_state==2;
p.load=p.preview_matches && ~uncertain;
p.start=ready && p.loaded_matches && ~running && ~uncertain && ~switchBusy;
if known
    p.device='FPGA 已查询';p.output='已停止';
    if running,p.output='正在输出';end
    if status.hardware_fault,p.output='FAULT / 需重新预装';end
end
if p.loaded_matches && ready
    p.draft='与预装一致';
    if running,p.next='参数已生效。';
    else,p.next='已确认预装。点击“3 开始输出”。';end
elseif p.preview_matches
    p.next='预览通过。点击“2 预装到 FPGA”；此操作先停止输出，预装后保持停止。';
    if ready,p.draft='已预览 / 与旧预装不同';end
elseif ready
    p.draft='编辑与预装不同';p.next='参数尚未应用。重新预览、预装后才能启动。';
end
if ~known && ~isempty(loadedCfg) && p.loaded_matches
    p.next='配置已确认，当前输出状态尚未读回。请先刷新状态。';
end
if known && status.hardware_fault,p.next='FPGA 已锁存故障。停止后重新预装；不会自动恢复。';end
if uncertain
    p.output='结果未知';p.next='命令结果未知，请刷新 FPGA 状态；不要重复启动或切换。';
end
if busy
    p.load=false;p.start=false;
    p.next='正在执行操作，请等待结果。';
end
end
function same=matches(settings,cfg)
same=false;if isempty(cfg),return,end
try
    rows=waveform_config_tools('compare',settings,cfg);
    same=~isempty(rows) && all(strcmp(rows(:,4),'一致'));
catch
    % Invalid drafts and unavailable H files cannot become ready in the UI.
end
end
