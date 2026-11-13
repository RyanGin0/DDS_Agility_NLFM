function tests=test_host_lifecycle
% Real Controller -> FpgaAdapter -> host driver -> injected byte transport.
tests=functiontests(localfunctions);
end
function setup(testCase)
clear waveform_controller cw_hop_control
root=fileparts(fileparts(mfilename('fullpath')));
addpath(fullfile(root,'tests'),fullfile(root,'app'),fullfile(root,'app','source','matlab'));
cap=radarlab.capabilities(fullfile(root,'app'));
peer=OfflineFpgaTransport(cap.expected_build_id32);
driver=OfflineHostDriver(fullfile(root,'app'),peer);
controller=radarlab.Controller(fullfile(root,'app'),driver);
cfg=controller.Config;cfg.mode='CW';cfg.frequency_input='DAC';
cfg.pulse_s=1e-6;cfg.pri_s=10e-6;cfg.f0_hz=100e6;cfg.f1_hz=100e6;
controller.edit(cfg);
testCase.TestData.controller=controller;testCase.TestData.peer=peer;testCase.TestData.root=root;
end
function teardown(testCase)
name=['host_lifecycle_' testCase.TestData.scenario];peer=testCase.TestData.peer;
records=struct('events',{peer.Events},'packet_sha256', ...
    {cellfun(@sha256_hex_compat,peer.Packets,'UniformOutput',false)},'hardware_accessed',false);
radarlab.AtomicFile.writeJson(fullfile(testCase.TestData.root,'audit',[name '.json']),records);
clear waveform_controller cw_hop_control
end
function testControllerLoadStartStop(testCase)
testCase.TestData.scenario='load_start_stop';
c=testCase.TestData.controller;p=testCase.TestData.peer;
c.connectFpga();verifyEqual(testCase,c.State.output,'STOPPED');
c.preview();c.preload();verifyEqual(testCase,c.State.config,'PRELOADED');
verifyFalse(testCase,p.Running);verifyTrue(testCase,c.can('start'));
c.start();verifyEqual(testCase,c.State.output,'RUNNING');
c.stop();verifyEqual(testCase,c.State.output,'STOPPED');verifyFalse(testCase,c.RiskUnknown);
verifyEqual(testCase,mutations(p),{'stop','nyquist','load','start','stop'});
end
function testOrdinaryToCwNeutralLoadAndBack(testCase)
testCase.TestData.scenario='ordinary_cw_ordinary';
c=testCase.TestData.controller;p=testCase.TestData.peer;
c.connectFpga();c.preview();c.preload();c.start();c.stop();
cfg=c.Config;cfg.mode='HOP';cfg.hop_mode='sequence';cfg.hop_custom_table=true;
cfg.hop_custom_hz=[7e9 9e9];cfg.codes=[1 2];
c.edit(cfg);c.preview();before=numel(p.Events);c.preload();
verifyEqual(testCase,c.State.output,'STOPPED');verifyTrue(testCase,c.Driver.Adapter.IsHop);
events=p.Events(before+1:end);selected=events(~ismember(events,{'hello','status','cw_status'}));
verifyEqual(testCase,selected,{'cw_stop','stop','nyquist','load','cw_begin','cw_point','cw_point','cw_code','cw_code','cw_seal'});
index=find(strcmp(p.Events,'load'),1,'last');neutral=p.Packets{index};
verifyEqual(testCase,typecast(neutral(173:180),'uint32'),uint32([0;0]));
% Two profile descriptors followed by the slot: only channel 0 enabled.
slotStart=256+2*104;verifyEqual(testCase,typecast(neutral(slotStart+9:slotStart+12),'uint32'),uint32(1));
verifyEqual(testCase,typecast(neutral(slotStart+21:slotStart+24),'uint32'),uint32(0));
segmentStart=256+2*104+64;
verifyEqual(testCase,typecast(neutral(segmentStart+45:segmentStart+52),'int64'),int64(0));
c.start();verifyEqual(testCase,c.State.output,'RUNNING');c.stop();
cfg=c.Config;cfg.mode='CW';c.edit(cfg);c.preview();before=numel(p.Events);c.preload();
events=p.Events(before+1:end);selected=events(~ismember(events,{'hello','status','cw_status'}));
verifyEqual(testCase,selected,{'cw_stop','stop','nyquist','load'});
verifyFalse(testCase,c.Driver.Adapter.IsHop);c.start();c.stop();
end
function testUnknownStartBlocksReplayAndStops(testCase)
testCase.TestData.scenario='unknown_start';
c=testCase.TestData.controller;p=testCase.TestData.peer;
c.connectFpga();c.preview();c.preload();p.FailNext='start';
verifyError(testCase,@()c.start(),'RadarLab:Unknown');
verifyEqual(testCase,c.State.output,'UNKNOWN');verifyTrue(testCase,c.RiskUnknown);
before=numel(p.Events);verifyError(testCase,@()c.start(),'Radar:Start');verifyEqual(testCase,numel(p.Events),before);
c.stop();verifyEqual(testCase,c.State.output,'STOPPED');verifyFalse(testCase,p.Running);
verifyEqual(testCase,sum(strcmp(p.Events,'start')),1);
verifyFalse(testCase,c.can('start')); % Reconnect/reload evidence is required.
end
function testFailedNeutralLoadNeverBeginsCw(testCase)
testCase.TestData.scenario='failed_neutral';
c=testCase.TestData.controller;p=testCase.TestData.peer;
c.connectFpga();c.preview();c.preload();
cfg=c.Config;cfg.mode='HOP';cfg.hop_mode='sequence';cfg.hop_custom_table=true;
cfg.hop_custom_hz=[7e9 9e9];cfg.codes=[1 2];c.edit(cfg);c.preview();p.FailNext='load';
verifyError(testCase,@()c.preload(),'CWSequence:Reset');
verifyFalse(testCase,any(strcmp(p.Events,'cw_begin')));verifyTrue(testCase,c.RiskUnknown);
verifyFalse(testCase,c.can('start'));c.stop();
verifyEqual(testCase,c.State.output,'STOPPED');verifyEqual(testCase,p.Events{end},'cw_stop');
end
function testUnknownStopCanBeExplicitlyRepeated(testCase)
testCase.TestData.scenario='unknown_stop';
c=testCase.TestData.controller;p=testCase.TestData.peer;
c.connectFpga();c.preview();c.preload();c.start();p.FailNext='stop';
c.stop();verifyEqual(testCase,c.State.output,'UNKNOWN');verifyTrue(testCase,c.RiskUnknown);
before=sum(strcmp(p.Events,'stop'));verifyFalse(testCase,c.can('start'));
c.stop();verifyEqual(testCase,c.State.output,'STOPPED');verifyFalse(testCase,c.RiskUnknown);
verifyEqual(testCase,sum(strcmp(p.Events,'stop')),before+1);
end
function events=mutations(peer)
events=peer.Events(~ismember(peer.Events,{'hello','status','cw_status'}));
end
