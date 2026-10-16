function tests=testFrequencyHopping
tests=functiontests(localfunctions);
end
function setupOnce(t)
r=fileparts(fileparts(fileparts(mfilename('fullpath'))));addpath(fullfile(r,'matlab'));t.TestData.root=r;
end
function testCapacities(t)
for n=[1 2 5 255 256]
 q=struct('rf_GHz',linspace(6.5,11.5,n),'codes',[n 1 n]);
 o=cw_hop_control('preview',struct('cw_sequence',q));
 verifyEqual(t,height(o.parameters),n);verifyEqual(t,o.codes,[n 1 n]);verifyEqual(t,o.plan.hop_mode,'sequence');
end
end
function testRandomAndSeed(t)
q=struct('rf_GHz',[7 9 11],'hop_mode','random','random_seed',4294967295);
p=cw_hop_plan(q);verifyEmpty(t,p.codes);verifyEqual(t,p.random_seed,intmax('uint32'));
o=cw_hop_control('preview',struct('cw_sequence',q));verifyEqual(t,o.parameters.DAC_channel,[0;1;1]);
q.random_seed=0;verifyFails(t,@()cw_hop_plan(q));
q.random_seed=1;q.rf_GHz=7;verifyFails(t,@()cw_hop_plan(q));
end
function testPackedPointParameters(t)
q=struct('rf_GHz',linspace(6.5,11.5,7),'codes',[7 1], ...
 'phase_deg',[0 90 180 270 360 -90 -1e-18],'amplitude',.5,'point_gain',linspace(0,1,7));
o=cw_hop_control('preview',struct('cw_sequence',q));c=o.point_commands;
verifyEqual(t,c(:,2),uint32((0:6)'));verifyEqual(t,c(:,3),uint32(q.rf_GHz(:)>=9));
phi=bitor(uint64(c(:,6)),bitshift(uint64(c(:,7)),32));
verifyEqual(t,phi(1:6),bitshift(uint64([0 1 2 3 0 3]'),58));verifyLessThan(t,phi(7),bitshift(uint64(1),60));
verifyEqual(t,c(:,8),uint32(round(.5*q.point_gain(:)*65535)));verifyEqual(t,o.begin_command,uint32([32 2 7 0 1]));
end
function testInvalidInputs(t)
q=struct('rf_GHz',[7 8],'codes',[1 2]);
for freq={[7 7],linspace(6.5,11.5,257),[6.4 8],[7 11.6],[7 NaN],[7 Inf]}
 p=q;p.rf_GHz=freq{1};verifyFails(t,@()cw_hop_plan(p));
end
for code={[],[0 1],[1 3],[1 1.5],ones(1,257)}
 p=q;p.codes=code{1};verifyFails(t,@()cw_hop_plan(p));
end
p=q;p.point_gain=[1 2];verifyFails(t,@()cw_hop_plan(p));
p=q;p.phase_deg=[0 NaN];verifyFails(t,@()cw_hop_plan(p));
p=q;p.hop_mode='bogus';verifyFails(t,@()cw_hop_plan(p));
end
function testConfigurationRoundTrip(t)
q=cw_hop_plan(struct('rf_GHz',linspace(6.5,11.5,256),'hop_mode','random','random_seed',123456));
p=cw_hop_plan(jsondecode(jsonencode(q)));verifyEqual(t,p,q);
f=[tempname '.mat'];cleanup=onCleanup(@()delete(f));save(f,'q');s=load(f);verifyEqual(t,cw_hop_plan(s.q),q);
end
function testEditor(t)
f=uifigure('Visible','off');cleanup=onCleanup(@()delete(f));e=cw_hop_editor(f,@()[]);
q=cw_hop_plan(struct('rf_GHz',linspace(6.5,11.5,256),'hop_mode','random','random_seed',73));e.Apply(q);
verifyEqual(t,cw_hop_plan(e.Read()),q);verifyEqual(t,char(e.Codes.Enable),'off');
e.Apply(struct('rf_GHz',[7 8 11],'codes',[3 1 2]));verifyEqual(t,e.Mode.Value,'sequence');verifyEqual(t,char(e.Codes.Enable),'on');
end
function testPanelsOffline(t)
f=uifigure('Visible','off');cleanup=onCleanup(@()delete(f));
a=cw_hop_panel(f,@()struct('fpga',struct('host','offline','port',5001,'expected_build_id',uint32(1))));
a.Apply(struct('rf_GHz',[7 8 11],'hop_mode','random'));r=a.Execute('preview');verifyEqual(t,r.plan.hop_mode,'random');
app=waveform_control_panel(t.TestData.root);finish=onCleanup(@()delete(app.Figure));app.Figure.Visible='off';
app.Mode.Value='cw_hopping';app.Mode.ValueChangedFcn([],[]);app.CWEditor.Apply(struct('rf_GHz',[7 8 11],'hop_mode','random'));
r=app.Execute('preview');verifyEqual(t,r.plan.hop_mode,'random');
end
function testCompleteHostTransactions(t)
for mode={'sequence','random'}
 clear cw_hop_control
 [cfg,log,~,~,~]=mockCwTransport();
 q=struct('rf_GHz',linspace(6.5,11.5,256),'hop_mode',mode{1},'codes',256:-1:1,'random_seed',uint32(73));
 cfg.cw_sequence=q;out=cw_hop_control('load',cfg);verifyTrue(t,out.status.preloaded);verifyFalse(t,out.status.running);
 out=cw_hop_control('start',cfg);verifyTrue(t,out.status.running);verifyTrue(t,out.status.ready);
 verifyTrue(t,out.status.waiting_first_trigger);verifyFalse(t,out.status.effective);verifyEqual(t,out.status.point_index,0);
 commands=log();ops=cellfun(@(c)c(1),commands);verifyEqual(t,nnz(ops==33),256);
 if strcmp(mode{1},'sequence'),verifyEqual(t,nnz(ops==34),256);else,verifyEqual(t,nnz(ops==34),0);end
 points=commands(ops==33);verifyEqual(t,cellfun(@(c)c(2),points),uint32(0:255));
 verifyEqual(t,points{end}(1:8)',outFromPreview(q,256));
 out=cw_hop_control('stop',cfg);verifyFalse(t,out.status.running);
end
end
function command=outFromPreview(q,index)
out=cw_hop_control('preview',struct('cw_sequence',q));command=out.point_commands(index,:);
end
function testIdentityAndLostStartReply(t)
clear cw_hop_control
[cfg,log,lost,setCap,setBuild]=mockCwTransport();cfg.cw_sequence=struct('rf_GHz',[7 11],'codes',[2 1]);
setBuild(43);verifyFails(t,@()cw_hop_control('load',cfg));verifyEmpty(t,log());setBuild(42);
setCap(hex2dec('43573531'));verifyFails(t,@()cw_hop_control('load',cfg));commands=log();verifyEqual(t,numel(commands),1);setCap(hex2dec('43575132'));
cw_hop_control('load',cfg);lost();verifyFails(t,@()cw_hop_control('start',cfg));
verifyFails(t,@()cw_hop_control('start',cfg));commands=log();verifyEqual(t,nnz(cellfun(@(c)c(1)==36,commands)),1);
out=cw_hop_control('status',cfg);verifyTrue(t,out.status.waiting_first_trigger);
out=cw_hop_control('stop',cfg);verifyFalse(t,out.status.running);
end
function [cfg,readLog,loseNextStart,setCap,setBuild]=mockCwTransport()
commands={};mode=0;sealed=false;running=false;ready=false;hop=0;n=0;len=0;seed=1;generation=1;drop=false;
cap=hex2dec('43575132');build=42;
cfg=struct('schema',3,'lab',struct('enabled',true),'fpga',struct('expected_build_id',uint32(42),'exchangeFcn',@exchange));
readLog=@readCommands;loseNextStart=@lose;setCap=@capability;setBuild=@identity;
 function value=readCommands,value=commands;end
 function lose,drop=true;end
 function capability(v),cap=v;end
 function identity(v),build=v;end
 function raw=exchange(packet)
  req=waveform.response(packet);
  if req.message_type==1
   payload=uint32([65536 775 524288 65536 3 1 1000 build hex2dec('56313038') hex2dec('30003') 128 256]);type=hex2dec('81');
  elseif req.message_type==hex2dec('11')
   payload=uint32([1 1 0 1]);type=hex2dec('92');
  else
   assert(req.message_type==hex2dec('1B'));w=typecast(req.payload,'uint32');assert(w(1)==uint32(hex2dec('43575132')));
   c=w(3:end);commands{end+1}=c;op=double(c(1));
   switch op
    case {1,37},running=false;ready=false;
    case 2,generation=double(c(2));
    case 32,len=double(c(2));n=double(c(3));hop=double(c(4));seed=double(c(5));mode=3;sealed=false;
    case 35,sealed=true;
    case 36,running=true;ready=true;if drop,drop=false;error('Waveform:UnknownOutcome','Injected lost START acknowledgement');end
   end
   payload=zeros(64,1,'uint32');payload(1)=mode;payload(5)=running;payload(18)=sealed;payload(19)=~running;
   payload(36)=generation;payload(41)=cap;payload(42:43)=intmax('uint32');payload(44)=ready;payload(46)=13;
   payload(47)=hop;payload(48)=n;payload(49)=len;payload(50)=seed;payload(51)=running;payload(53)=seed;
   payload(54:56)=uint32([256 256 7]);type=hex2dec('9B');
  end
  raw=waveform.frame(type,req.transaction_id,typecast(payload(:),'uint8'),32);
 end
end
function verifyFails(t,f)
failed=false;try,f();catch,failed=true;end
verifyTrue(t,failed,'Invalid plan must be rejected before device access');
end
