function api=cw_hop_panel(parent,cfgFcn)
% Compact controls embedded in the existing waveform-control tab group.
loaded=false;active=false;busy=false;loadedPlan=[];loadedEndpoint=[];
g=uigridlayout(parent,[4 1]);g.RowHeight={38,260,40,'1x'};
uilabel(g,'Text','多频点 CW · 开始后等待首触发；每个有效外触发切换一次','FontWeight','bold','WordWrap','on');
editor=cw_hop_editor(g,@()edited([],[]));freq=editor.Frequency;codes=editor.Codes;amp=editor.Amplitude;
bar=uigridlayout(g,[1 6]);bar.ColumnWidth={'1x','1x','1x','1x','1x','1x'};
ops={'preview','connect','load','start','stop','status'};labels={'检查与预览','连接查询','预装','开始等待','停止','刷新状态'};
buttons=gobjects(1,6);
for k=1:6,op=ops{k};buttons(k)=uibutton(bar,'Text',labels{k},'ButtonPushedFcn',@(~,~)execute(op));end
info=uitextarea(g,'Editable','off','Value',{'RF范围6.5–11.5 GHz；最多256个不同频点；码流最多256项，填频点编号。', ...
 '6.5–9 GHz使用第一路，9–11.5 GHz使用第二路；每次只启用一条RF路径。', ...
 '开始后等待首触发；码流循环，随机相邻不重复；忙时触发拒绝并计数。', ...
 '实际数字幅度=公共幅度×各点幅度系数；修改后停止并重新预装。示波器采集使用原面板。'});
api=struct('IsActive',@()active,'Stop',@()execute('stop'),'Execute',@execute,'Read',@readPlan,'Apply',@applyPlan,'Frequency',freq,'Codes',codes,'Amplitude',amp,'Info',info);
parent.UserData=api;
try
 initial=cfgFcn();
 info.Value=[{sprintf('多频点固件：0x%08X；连接时严格核对，旧固件无法预装。',initial.fpga.expected_build_id)};info.Value(:)];
 if isfield(initial,'cw_delivery'),info.Value=[info.Value(:);{initial.cw_delivery.timing}];end
catch err,info.Value=[{['固件配置未就绪：' err.message]};info.Value(:)];end
 function q=readPlan
  q=editor.Read();
 end
 function applyPlan(q)
  editor.Apply(q);loaded=false;loadedPlan=[];
 end
 function edited(~,~),loaded=false;end
 function out=execute(action)
  out=[];if busy,return,end
  busy=true;set(buttons,'Enable','off');cleanup=onCleanup(@()release());
  try
   if strcmp(action,'preview'),out=cw_hop_control('preview',struct('cw_sequence',readPlan()));info.Value=cellstr(evalc('disp(out.parameters)'));return,end
   cfg=cfgFcn();cfg.cw_sequence=readPlan();
   endpoint={cfg.fpga.host,cfg.fpga.port,cfg.fpga.expected_build_id};
   if strcmp(action,'start')
    assert(loaded && isequaln(loadedPlan,cfg.cw_sequence) && isequaln(loadedEndpoint,endpoint), ...
      'CWSequence:Reload','参数、设备或固件已改变，须停止后重新预装。');
   end
   if strcmp(action,'load'),assert(~active,'先停止当前CW循环，再重新预装');end
   if strcmp(action,'load'),loaded=false;loadedPlan=[];end
   out=cw_hop_control(action,cfg);
   if strcmp(action,'preview')
    lines=cellstr(evalc('disp(out.parameters)'));info.Value=[{sprintf('离线检查通过；目标固件 0x%08X；尚未连接或预装。',cfg.fpga.expected_build_id)};lines(:)];
   elseif isfield(out,'status')
    st=out.status;active=st.running;if strcmp(action,'load'),loaded=st.preloaded;loadedPlan=cfg.cw_sequence;loadedEndpoint=endpoint;end
    info.Value={sprintf('已接收命令 | 已预装=%d | 已输出=%d | READY=%d | FAULT=%d',st.preloaded,st.effective,st.ready,st.fault), ...
      sprintf('当前码元=%d，频点=%d；接受触发=%u，拒绝触发=%u；切换事件=%u，DAC确认事件=%u',st.sequence_index,st.point_index,st.accepted,st.rejected,st.event_id,st.confirmed_event_id), ...
      sprintf('模式=%s；频点数=%d；等待首次触发=%d；种子=%u',st.hop_mode,st.point_count,st.waiting_first_trigger,st.random_seed)};
   end
  catch err
   info.Value={['操作失败：' err.message],'未自动重发；结果不明时查询状态，再显式停止。'};
   if nargout,rethrow(err);end
  end
 end
 function release,busy=false;set(buttons,'Enable','on');end
end
