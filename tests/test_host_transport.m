function tests=test_host_transport
% Offline gateways only. No device, TCP, VISA, or instrument calls.
tests=functiontests(localfunctions);
end

function setupOnce(testCase)
root=fileparts(fileparts(mfilename('fullpath')));
addpath(fullfile(root,'tests'),fullfile(root,'MATLAB','app'),fullfile(root,'MATLAB','app','source','matlab'));
testCase.TestData.root=root;
end

function testInvalidCwReplyRemainsUnknown(testCase)
checkInvalidReply(testCase,'type','CWSequence:Response');
end

function testShortCwReplyRemainsUnknown(testCase)
checkInvalidReply(testCase,'length','CWSequence:Response');
end

function testDirtyCwReplyRemainsUnknown(testCase)
checkInvalidReply(testCase,'dirty','CWSequence:Rejected');
end

function checkInvalidReply(testCase,fault,expectedError)
clear cw_hop_control
cleanup=onCleanup(@()clearDriver()); %#ok<NASGU>
cfg=waveform.example('NLFM_DEMO');cfg.schema=3;cfg.lab.enabled=true;
cfg.fpga.expected_build_id=uint32(123);cfg.fpga.exchangeFcn=@fake;
starts=0;
verifyError(testCase,@()cw_hop_control('stop',cfg),expectedError);
verifyError(testCase,@()cw_hop_control('start',cfg),'CWSequence:UnknownOutcome');
verifyEqual(testCase,starts,0);

 function raw=fake(packet)
  tx=typecast(packet(13:16),'uint32');
  if packet(7)==1
   words=uint32([hex2dec('10000') hex2dec('31F') 524288 65536 0 0 1000 123 hex2dec('56313038') hex2dec('30003') 128 256]);
   raw=waveform.frame(hex2dec('81'),tx,typecast(words,'uint8'));return
  end
  command=typecast(packet(41:44),'uint32');
  words=zeros(64,1,'uint32');words(1)=3;words(18)=1;words(19)=1;
  words(41)=uint32(hex2dec('43575132'));words(44)=1;words(46)=1;
  words(54)=256;words(55)=256;words(56)=7;
  message=hex2dec('9B');
  if command==1 && strcmp(fault,'type'),message=hex2dec('97');end
  if command==1 && strcmp(fault,'length'),words=words(1:63);end
  if command==36,starts=starts+1;words(5)=1;end
  raw=waveform.frame(message,tx,typecast(words,'uint8'));
  if command==1 && strcmp(fault,'dirty')
   raw(29:32)=typecast(uint32(27),'uint8');raw(25:28)=0;
   raw(25:28)=typecast(correction_image.crc32(raw(1:32)),'uint8');
  end
 end
end

function testBuildGateBeforeTransport(testCase)
cfg=waveform.example('NLFM_DEMO');cfg.schema=3;cfg.lab.enabled=true;
if isfield(cfg.fpga,'expected_build_id'),cfg.fpga=rmfield(cfg.fpga,'expected_build_id');end
cfg.fpga.exchangeFcn=@(~)error('Test:UnexpectedTransport','No network permitted');
verifyError(testCase,@()waveform_controller('start',cfg),'Waveform:BuildIdentity');
end

function testFrameCrcRoundtrip(testCase)
raw=waveform.frame(hex2dec('81'),7,uint8(1:48));
r=waveform.response(raw);
verifyEqual(testCase,r.transaction_id,uint32(7));
verifyEqual(testCase,r.payload,uint8((1:48)'));
raw(end)=bitxor(raw(end),uint8(1));
verifyError(testCase,@()waveform.response(raw),'Waveform:Response');
end

function clearDriver
clear cw_hop_control
end

function testAdapterTransitionsAndEndpoint(testCase)
cfg=waveform.example('NLFM_DEMO');
gate=struct('waveform',@command,'hop',@command,'wait',@(~,~,~)[]);
adapter=radarlab.FpgaAdapter(fullfile(testCase.TestData.root,'MATLAB','app'),gate);
adapter.connect(cfg);verifyTrue(testCase,adapter.Connected);
cfg.fpga.expected_build_id=adapter.Cfg.fpga.expected_build_id;
adapter.preload(struct('cfg',cfg));verifyFalse(testCase,adapter.LastStatus.hardware_running);
adapter.start();verifyTrue(testCase,adapter.LastStatus.hardware_running);
adapter.stop();verifyFalse(testCase,adapter.LastStatus.hardware_running);
other=cfg;other.fpga.host='offline-invalid';
verifyError(testCase,@()adapter.preload(struct('cfg',other)),'RadarLab:Endpoint');
adapter.disconnect();verifyFalse(testCase,adapter.Connected);
verifyError(testCase,@()adapter.start(),'RadarLab:Disconnected');
 function out=command(action,~)
  out=struct('status',struct('hardware_running',strcmp(action,'start'), ...
   'hardware_fault',false,'preloaded',true));
 end
end

function testAdapterUnknownRetiresEvidence(testCase)
cfg=waveform.example('NLFM_DEMO');
gate=struct('waveform',@command,'hop',@command,'wait',@(~,~,~)[]);
adapter=radarlab.FpgaAdapter(fullfile(testCase.TestData.root,'MATLAB','app'),gate);
adapter.connect(cfg);
cfg.fpga.expected_build_id=adapter.Cfg.fpga.expected_build_id;
verifyError(testCase,@()adapter.preload(struct('cfg',cfg)),'RadarLab:Unknown');
verifyFalse(testCase,adapter.Connected);verifyEmpty(testCase,fieldnames(adapter.LastStatus));
 function out=command(action,~)
  out=struct('unknown_outcome',strcmp(action,'load'),'status', ...
   struct('hardware_running',false,'hardware_fault',false,'preloaded',true));
 end
end

function testControllerOfflineRepeatPreview(testCase)
driver=struct('disconnectScope',@()[],'disconnectFpga',@()[],'configureEndpoint',@(~)[]);
controller=radarlab.Controller(fullfile(testCase.TestData.root,'MATLAB','app'),driver);
cfg=controller.Config;cfg.mode='CW';
controller.edit(cfg);controller.preview();first=controller.Compiled.packet;
controller.preview();verifyEqual(testCase,controller.Compiled.packet,first);
cfg.amplitude=.25;controller.edit(cfg);verifyEmpty(testCase,controller.Compiled);
verifyFalse(testCase,controller.can('start'));verifyFalse(testCase,controller.EverHardwareContact);
end

function testIeeeBlockBoundaries(testCase)
for value={uint8(['#13abc' char(10)]),uint8(['#13abc' char(13) char(10)])}
 data=value{1}(:);cursor=0;
 verifyEqual(testCase,waveform.readIeeeBlock(@read,3),data);
 cursor=0;verifyError(testCase,@()waveform.readIeeeBlock(@read,2),'Waveform:ScopeBlock');
end

 function bytes=read(count)
  bytes=data(cursor+(1:count));cursor=cursor+count;
 end
end

function testFailedScopeReadRetiresControllerConnection(testCase)
driver=OfflineFailedScopeDriver;
controller=radarlab.Controller(fullfile(testCase.TestData.root,'MATLAB','app'),driver);
controller.connectScope();
verifyEqual(testCase,controller.State.scope,'CONNECTED');
verifyNotEmpty(testCase,controller.ScopeReceipt);
verifyError(testCase,@()controller.readScopeSettings(),'Test:ScopeTransport');
verifyFalse(testCase,driver.ScopeConnected);
verifyEqual(testCase,controller.State.scope,'ERROR');
verifyEmpty(testCase,controller.ScopeReceipt);
verifyFalse(testCase,controller.can('capture'));
verifyFalse(testCase,controller.can('apply_scope'));
end

function testQuotedDirectoryKeepsTrailingSeparator(testCase)
paths=radarlab.Paths.get(fullfile(testCase.TestData.root,'MATLAB','app'));
parent=[tempdir 'dds quoted parent' filesep];
child=fullfile(parent,'child');
args={paths.python_executable,'-I','-B',paths.path_resolver_script,parent,child};
command=strjoin(cellfun(@waveform.quoteCommandArgument,args,'UniformOutput',false),' ');
[status,output]=system(command);
verifyEqual(testCase,status,0,output);
resolved=jsondecode(output);
verifyNumElements(testCase,resolved,2);
verifyEqual(testCase,char(resolved{2}),char(fullfile(resolved{1},'child')));
end
