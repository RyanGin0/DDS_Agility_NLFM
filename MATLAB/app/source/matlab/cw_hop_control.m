function out=cw_hop_control(action,cfg,progress)
if nargin<3,progress=[];end
% CWQ2: up to 256 points; sequence or random; first output needs a trigger.
% cfg.cw_sequence.rf_GHz=[7 8 8.8 9.8 11];
% cfg.cw_sequence.codes=[1 4 2 5 3]; % each entry is a frequency-table index
% load -> start; each accepted trigger advances one code, wrapping to first.
persistent transaction unknown
if isempty(transaction),transaction=uint32(1000);unknown=false;end
action=lower(string(action));
assert(ismember(action,["preview","connect","status","load","start","stop"]),'Unsupported CW sequence action');
out=struct('operation',action,'hardware_or_rf_acceptance',false);
if ismember(action,["preview","load"])
 q=cw_hop_plan(cfg.cw_sequence);f=q.rf_GHz(:);codes=q.codes(:);n=numel(f);
 amplitude=q.amplitude;pointGain=q.point_gain(:);phase=q.phase_deg(:);
 path=double(f>=9);lo=6.05+2.5*path;dac=f-lo;
 out.parameters=table((1:n)',f,path,dac,'VariableNames',{'Point','RF_GHz','DAC_channel','DAC_GHz'});
 out.parameters.DigitalAmplitude=amplitude*pointGain;
 out.codes=codes';out.max_codes=256;out.max_points=256;out.plan=q;
 out.hold='wait for first trigger, then continuous until next accepted trigger';
 pointCommands=zeros(n,8,'uint32');
 for k=1:n
  step=uint64(round(dac(k)/6.4*2^60));
  phi=bitand(uint64(round(mod(phase(k),360)/360*2^60)),bitshift(uint64(1),60)-uint64(1));
  pointCommands(k,:)=uint32([33 k-1 path(k) bitand(step,uint64(4294967295)) bitshift(step,-32) ...
   bitand(phi,uint64(4294967295)) bitshift(phi,-32) round(amplitude*pointGain(k)*65535)]);
 end
 out.point_commands=pointCommands;
 out.begin_command=uint32([32 numel(codes) n strcmp(q.hop_mode,'random') double(q.random_seed)]);
 if action=="preview" && ~isfield(cfg,'ch'),return,end
 % Validate the reset path offline too, before any HELLO/STOP/LOAD.
 try
  neutral=cw_hop_neutral(cfg);[~,out.neutral_report]=waveform.compile(neutral);
 catch err
  error('CWSequence:LocalPreflight','捷变频本地预检失败（尚未访问硬件）：%s',err.message);
 end
 if action=="preview",return,end
end
waveform.requireBuildIdentity(cfg,action);
out.hello=waveform.bootHello(cfg,'hello');
if unknown && ~ismember(action,["status","connect","stop"])
 error('CWSequence:UnknownOutcome','Query status and explicitly stop before another mutation');
end
st=send(9,uint32(0));assert(st(41)==uint32(hex2dec('43575132')),'Firmware lacks CWQ2 capability');epoch=st(46);
assert(st(54)==256 && st(55)==256 && bitand(st(56),uint32(7))==7,'CWSequence:Capability','Incomplete CWQ2 capabilities');
switch action
 case {"connect","status"},out.status=decode(st);
 case "stop",out.status=decode(send(1,epoch));unknown=false;
 case "start"
  assert(st(1)==3 && st(18)==1 && st(5)==0,'Load and stop the CWQ2 sequence before START');send(36,epoch);
  for poll=1:5,pause(.001);out.status=decode(send(9,epoch));if out.status.running && out.status.ready,break,end;end
  assert(out.status.running && out.status.ready,'CW did not enter armed/ready state');
 case "load"
  % Stop both the CW and historical waveform paths, wait for real drain.
  send(1,epoch);pause(.02);st=send(9,epoch);assert(st(5)==0 && st(19)==1,'FPGA has not reached safe idle');
  % Current RTL rejects legacy BEGIN mode=2 (waveform_command_decoder.sv).
  % Clear retained QUALITY enables through the supported ordinary LOAD path,
  % which issues BEGIN mode 0/1 with compensation=0 and never STARTs output.
  reportProgress('清除旧补偿配置（零幅度预加载，不启动输出）');
  reset=waveform_controller('load',neutral);
  assert(isfield(reset,'status') && reset.status.preloaded && ~reset.status.hardware_running && ...
   ~reset.status.hardware_fault && ~reset.unknown_outcome,'CWSequence:Reset','普通预加载未确认清除补偿并停止，未进入 CWQ2。');
  out.reset_receipt=reset;
  send(out.begin_command,epoch);
  for k=1:n,send(pointCommands(k,:),epoch);if mod(k,32)==0 || k==n,reportProgress(sprintf('下发频点 %d/%d',k,n));end,end
  for k=1:numel(codes),send([34 k-1 codes(k)-1],epoch);if mod(k,32)==0 || k==numel(codes),reportProgress(sprintf('下发码流 %d/%d',k,numel(codes)));end,end
  send(35,epoch);out.status=decode(send(9,epoch));assert(out.status.preloaded && ~out.status.running,'CW sequence not sealed');
end
 function reportProgress(message)
  if ~isempty(progress),progress(message);drawnow limitrate nocallbacks;end
 end
 function words=send(args,ep)
  command=zeros(32,1,'uint32');command(1:numel(args))=uint32(args);
  payload=typecast([uint32(hex2dec('43575132'));uint32(ep);command],'uint8');
  transaction=transaction+1;packet=waveform.frame(hex2dec('1B'),transaction,payload,32);
  try
   r=waveform.response(waveform.exchange(cfg,packet));
   if r.transaction_id~=transaction,error('CWSequence:UnknownOutcome','CW reply transaction mismatch');end
   if r.status_code==0
    assert(r.message_type==hex2dec('9B') && numel(r.payload)==256, ...
     'CWSequence:Response','Invalid CW response');
   end
  catch err
   % A CRC-valid but malformed reply is not evidence of non-delivery either.
   unknown=true;rethrow(err);
  end
  if r.status_code~=0,if ismember(r.status_code,uint32([21 27])),unknown=true;end;error('CWSequence:Rejected','CW command %d rejected: status %d',command(1),r.status_code);end
  words=typecast(r.payload,'uint32');assert(words(32)==0,'PL command rejected');
 end
end
function st=decode(w)
st=struct('mode',w(1),'preloaded',w(1)==3 && logical(w(18)),'running',w(1)==3 && logical(w(5)),'ready',logical(w(44)), ...
 'fault',logical(w(6)),'sequence_index',index(w(42)),'point_index',index(w(43)), ...
 'accepted',w(28),'rejected',w(29),'event_id',w(45),'confirmed_event_id',w(17),'epoch',w(46), ...
 'input_cycle',uint64(w(26))+bitshift(uint64(w(27)),32), ...
 'first_output_cycle',uint64(w(14))+bitshift(uint64(w(15)),32), ...
 'timing_valid',w(16)~=0 && w(16)==w(17) && w(17)==w(45) && ~w(6),'raw',w);
st.hop_mode='sequence';if w(47)==1,st.hop_mode='random';end
st.point_count=double(w(48));st.sequence_length=double(w(49));st.random_seed=w(50);
st.waiting_first_trigger=st.running && logical(w(51));st.has_current=logical(w(52));
st.rng_state=w(53);st.max_points=double(w(54));st.max_codes=double(w(55));
st.ready=st.running && st.ready && ~st.fault;
st.effective=st.running && st.has_current && st.timing_valid && ~st.fault;
end

function v=index(w)
if w==intmax('uint32'),v=0;else,v=double(w)+1;end
end
