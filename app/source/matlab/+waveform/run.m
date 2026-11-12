function [out,session]=run(cfg,session)
%RUN Independent waveform entry. Read-only preview/connect/status never start.
% Caller retains session, including unknown outcome. No automatic replay/boot.
uiStarted=tic;
if nargin<2 || isempty(session)
 session=struct('transaction',uint32(1),'operation',uint32(1),'epoch',uint32(0), ...
     'plan',uint8([]),'pending_plan',uint8([]),'pending_action',"",'pending_operation',uint32(0),'unknown',false);
end
if ~isfield(session,'receipt'),session.receipt=[];end
action=string(cfg.operation);
if ismember(action,["switch_profile","switch_group","measure_switch","arm","disarm"])
 error('Waveform:RemovedMode','波形组捷变已移除，请使用多频点 CW 捷变频。');
end
if action=="getcaps",action="connect";end
waveform.requireBuildIdentity(cfg,action);
schema3=isfield(cfg,'schema') && cfg.schema==3;
labCompact=isfield(cfg,'lab') && isstruct(cfg.lab) && isfield(cfg.lab,'enabled') && cfg.lab.enabled;
if ~isfield(cfg,'schema') && ~isempty(session.plan) && numel(session.plan)>=256
 schema3=typecast(session.plan(37:40),'uint32')==3;
end
if ~isfield(cfg,'lab') && schema3 && ~isempty(session.plan)
 labCompact=bitand(typecast(session.plan(205:208),'uint32'),uint32(16))~=0;
end
if session.unknown && ~ismember(action,["preview","connect","status","stop","scope_connect","capture"])
 error('Waveform:UnknownOutcome','Resolve status or explicitly STOP before a new mutation');
end
out=struct('operation',action,'hardware_or_rf_acceptance',false, ...
    'receipt',session.receipt,'received',~isempty(session.receipt) && session.receipt.received);
if action=="preview"
 [out.packet,out.preview]=waveform.compile(cfg);out.T_UI_s=toc(uiStarted);return
elseif action=="scope_connect" || action=="capture"
 if action=="scope_connect",op='connect';else,op='capture';end
 out.scope=waveform.scope(cfg,op);out.T_UI_s=toc(uiStarted);return
end
% Compilation and local validation precede any device action.
packet=[];report=[];
if ismember(action,["apply","load","load_profiles"])
 if session.unknown,error('Waveform:UnknownOutcome','Resolve status or explicitly STOP before a new mutation');end
 [packet,report]=waveform.compile(cfg);
elseif ~ismember(action,["connect","status","stop","start"])
 error('Waveform:Action','Unknown action');
end
probeCfg=cfg;if schema3,probeCfg.schema=3;end
if labCompact,probeCfg.lab=struct('enabled',true);end
if action=="connect"
 out.hello=waveform.bootHello(probeCfg,'hello');out.T_host_s=out.hello.host_elapsed_s;
 if bitand(out.hello.capabilities,uint32(16))==0,error('Waveform:Firmware','HELLO has no V1 plan capability');end
end
if schema3 && action~="connect"
 out.hello=waveform.bootHello(probeCfg,'hello'); % Fail before any mutation on old ABI.
end
if isfield(out,'hello'),out.capabilities=out.hello;end
% Discover epoch and reconcile without H/LUT compilation. One query per call.
wireSchema=2;if schema3,wireSchema=3;end
% STATUS discovers the current epoch even after JTAG reboot. Supplying the
% cached epoch would reject the read before stale plans can be invalidated.
% Mutating commands below still use the verified current epoch.
tx=session.transaction;query=waveform.control([],hex2dec('16'),tx,session.operation,uint32(0),wireSchema,labCompact);
started=tic;raw=waveform.exchange(cfg,query);r=waveform.response(raw);
if r.transaction_id~=tx,error('Waveform:Identity','Status transaction mismatch');end
snapshot=waveform.status(raw);out.status=snapshot;out.T_status_host_s=toc(started);
if schema3
 receiptIdentity=struct('build_id',out.hello.build_id,'boot_epoch',snapshot.boot_epoch, ...
     'transaction_id',tx,'operation_id',snapshot.operation_id);
 session.receipt=waveform.commandReceipt('status',session.receipt,receiptIdentity);
end
session.transaction=next(tx);
if session.epoch~=0 && session.epoch~=snapshot.boot_epoch
 session.plan=[];session.unknown=true;session.pending_operation=0;
end
session.epoch=snapshot.boot_epoch;
session.operation=uint32(max(double(session.operation),double(snapshot.operation_id)+1));
if session.operation==intmax('uint32'),error('Waveform:Identity','Operation ID exhausted; never wrap');end
if session.unknown && session.pending_operation~=0 && snapshot.operation_id==session.pending_operation
 out.resolved_operation=session.pending_operation;out.resolved_error=snapshot.last_error;
 % Only a terminal error or proven published generation is known. Dirty/unsealed
 % state remains unknown until STOP. Status does not infer a hardware rollback.
 known=snapshot.last_error~=0 && snapshot.run_state~=2;
 if ~snapshot.dirty && snapshot.run_state~=2
  if ismember(session.pending_action,["load","load_profiles"]),known=snapshot.sealed && snapshot.run_state==0;
  elseif session.pending_action=="stop",known=snapshot.run_state==0;
  else,known=snapshot.sealed && snapshot.run_state==1 && snapshot.active_generation==snapshot.ram_generation;
  end
 end
 if known
  if snapshot.last_error==0 && ~isempty(session.pending_plan),session.plan=session.pending_plan;end
  if ~isempty(session.receipt) && session.receipt.received
   if snapshot.last_error==0,session.receipt.outcome='CONFIRMED';else,session.receipt.outcome='REJECTED';end
  end
  session.unknown=false;session.pending_operation=0;
 end
end
out.receipt=session.receipt;out.received=~isempty(session.receipt) && session.receipt.received;
if ~session.unknown && snapshot.schema==3 && ~snapshot.preloaded
 % CLEAR_FAULT does not make a revoked plan reusable. Only a new LOAD can.
 session.plan=[];session.pending_plan=[];
end
if action=="connect" || action=="status",out.unknown_outcome=session.unknown;out.T_UI_s=toc(uiStarted);return,end
if session.unknown && action~="stop",error('Waveform:UnknownOutcome','Unknown outcome: query or explicitly STOP');end
op=session.operation;tx=session.transaction;expected=[];
switch action
 case {"load","load_profiles"},request=waveform.control(packet,hex2dec('13'),tx,op,session.epoch);expected=148;
 case "apply",request=waveform.control(packet,hex2dec('15'),tx,op,session.epoch);expected=149;
 case "start"
  if isempty(session.plan),error('Waveform:Plan','No retained sealed plan; load first');end
  request=waveform.control(session.plan,hex2dec('14'),tx,op,session.epoch);expected=149;
 case "stop",request=waveform.control([],hex2dec('17'),tx,op,session.epoch,wireSchema,labCompact);expected=150;

end
% Store identity BEFORE sending. Every transport failure leaves it uncertain.
session.pending_operation=op;session.pending_action=action;session.pending_plan=packet;
session.unknown=true;session.transaction=next(tx);session.operation=next(op);
if schema3
 receiptIdentity=struct('build_id',out.hello.build_id,'boot_epoch',snapshot.boot_epoch, ...
     'transaction_id',tx,'operation_id',op);
 session.receipt=waveform.commandReceipt('begin',[],receiptIdentity);
end
out.receipt=session.receipt;out.received=false;
started=tic;
try
 raw=waveform.exchange(cfg,request);r=waveform.response(raw);
 if r.transaction_id~=tx,error('Waveform:Identity','Response transaction mismatch');end
 if r.status_code~=0
  if ismember(double(r.status_code),[21 27])
   out.state='UNKNOWN';out.operation_id=op;
  else
   session.unknown=false;session.pending_operation=0;out.state='REJECTED';
   if schema3,session.receipt.outcome='REJECTED';out.receipt=session.receipt;end
  end
  out.response=r;out.T_host_s=toc(started);out.T_UI_s=toc(uiStarted);return
 end
 if r.message_type~=expected || numel(r.payload)~=32,error('Waveform:Response','Unexpected terminal response');end
 w=typecast(r.payload,'uint32');
 if w(1)~=op,error('Waveform:Identity','Response operation mismatch');end
 if action~="stop"
  if w(2)~=typecast(request(41:44),'uint32') || bitand(w(7),uint32(65535))~=typecast(request(173:176),'uint32') || w(3)==0
   error('Waveform:Identity','Response plan/mode/storage identity mismatch');
  end

 end
 if schema3
  % Reached only after response CRC, transaction, operation and plan checks.
  session.receipt=waveform.commandReceipt('terminal',session.receipt,receiptIdentity);
 end
 session.unknown=false;session.pending_operation=0;out.state='CONFIRMED';out.response=r;
 out.T_host_s=toc(started);out.T_server_operation_s=double(w(6))/1000;out.server_mode=bitand(w(7),uint32(65535));
 if ismember(action,["apply","load","load_profiles","start"]),out.T_apply_s=out.T_server_operation_s;end
 if ~isempty(packet),session.plan=packet;out.preview=report;end
 if action=="stop",session.unknown=false;end
catch err
 out.state='UNKNOWN';out.operation_id=op;out.error=err.message;out.T_host_s=toc(started);
end
out.receipt=session.receipt;out.received=~isempty(session.receipt) && session.receipt.received;
% An optional diagnostic read cannot revoke an already validated terminal ACK.
if ismember(action,["switch_profile","switch_group","measure_switch"]) && strcmp(out.state,'CONFIRMED')
 try
  out.PL_timing=waveform.timings(cfg,op);
 catch diagnostic
  out.PL_timing=struct('available',false,'T_switch_digital_s',NaN,'T_gap_s',NaN, ...
   'T_switch_RF_s',NaN,'error',diagnostic.message);
 end
end
out.T_UI_s=toc(uiStarted);
end
function value=next(value)
if value==intmax('uint32'),error('Waveform:Identity','Identity exhausted; never wrap');end
value=value+uint32(1);
end
