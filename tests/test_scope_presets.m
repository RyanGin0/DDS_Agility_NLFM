function tests=test_scope_presets
tests=functiontests(localfunctions);
end

function setupOnce(testCase)
repo=fileparts(fileparts(mfilename('fullpath')));
root=fullfile(repo,'MATLAB','app');previous=path;
addpath(fullfile(repo,'tests'),root,fullfile(root,'source','matlab'));
testCase.addTeardown(@()path(previous));
testCase.TestData.root=root;
end

function testSelectModelAndInheritDriverSettings(testCase)
[root,file]=fixture(testCase,'UXR0134A');
incoming=radarlab.defaults();
[~,uxr]=radarlab.InstrumentConfig.load(root,incoming);
[~,driver]=radarlab.settings(uxr,root);
verifyEqual(testCase,driver.scope.profile,'UXR0134A');
verifyEqual(testCase,driver.scope.channel_count,4);
verifyTrue(testCase,driver.scope.clip_query && driver.scope.bandwidth_query);
verifyEqual(testCase,uxr.scope_host,'192.0.2.10');
verifyEqual(testCase,uxr.scope_points,3200000);
document=jsondecode(fileread(file));document.active.scope='DSOZ592A';
radarlab.AtomicFile.writeJson(file,document);
[~,dsoz]=radarlab.InstrumentConfig.load(root,uxr);
[~,driver]=radarlab.settings(dsoz,root);
verifyEqual(testCase,driver.scope.profile,'DSOZ592A');
verifyEqual(testCase,driver.scope.channel_count,2);
verifyFalse(testCase,driver.scope.clip_query || driver.scope.bandwidth_query);
verifyEqual(testCase,driver.scope.settings.trigger.source,'AUX');
verifyEqual(testCase,driver.scope.channels,[1 2]);
verifyEqual(testCase,dsoz.scope_host,'192.0.2.11');
verifyEqual(testCase,dsoz.scope_serial,'TEST_DSOZ');
verifyEqual(testCase,dsoz.scope_points,2400000);
end

function testCompactPresetWithSignalOnChannelTwo(testCase)
[root,file]=fixture(testCase,'DSOZ592A');
doc=jsondecode(fileread(file));
doc.profiles.scope(2).settings.scope_signal_channel=2;
doc.profiles.scope(2).settings.scope_monitor_channel=1;
radarlab.AtomicFile.writeJson(file,doc);
[expanded,cfg]=radarlab.InstrumentConfig.load(root,radarlab.defaults());
verifyEqual(testCase,cfg.scope_signal_channel,2);
verifyEqual(testCase,[cfg.scope_channel_settings.channel],1);
radarlab.InstrumentConfig.save(root,expanded);
verifyEqual(testCase,radarlab.InstrumentConfig.read(file),expanded);

rows=cfg.scope_channel_settings;
rows.channel=2;
doc.profiles.scope(2).settings.scope_channel_settings=rows;
radarlab.AtomicFile.writeJson(file,doc);
verifyError(testCase,@()radarlab.InstrumentConfig.read(file),'Radar:InstrumentConfig');
end

function testCompactJsonRoundtripsAndKeepsOtherScope(testCase)
[root,file]=fixture(testCase,'DSOZ592A');
[doc,current]=radarlab.InstrumentConfig.load(root,radarlab.defaults());
current.scope_scale_v=.12;
doc=radarlab.InstrumentConfig.capture(doc,current);
radarlab.InstrumentConfig.save(root,doc);
raw=jsondecode(fileread(file));
if iscell(raw.profiles.scope),uxr=raw.profiles.scope{1};dsoz=raw.profiles.scope{2};
else,uxr=raw.profiles.scope(1);dsoz=raw.profiles.scope(2);end
verifyFalse(testCase,isfield(uxr.settings,'scope_channel_count'));
verifyFalse(testCase,isfield(dsoz.settings,'scope_driver'));
verifyEqual(testCase,dsoz.settings.scope_scale_v,.12);
verifyEqual(testCase,radarlab.InstrumentConfig.read(file),doc);
verifyEqual(testCase,uxr.settings.scope_host,'192.0.2.10');
end

function testExplicitLegacyScopeCapabilitiesArePreserved(testCase)
[root,file]=fixture(testCase,'UXR0134A');
doc=radarlab.InstrumentConfig.read(file);
doc.profiles.scope(1).settings.scope_clip_query=false;
doc.profiles.scope(1).settings.scope_bandwidth_query=false;
doc.profiles.scope(1).settings.scope_nominal_bandwidth_hz=10e9;
radarlab.InstrumentConfig.save(root,doc);
[~,cfg]=radarlab.InstrumentConfig.load(root,radarlab.defaults());
[~,driver]=radarlab.settings(cfg,root);
verifyFalse(testCase,driver.scope.clip_query || driver.scope.bandwidth_query);
verifyEqual(testCase,driver.scope.nominal_bandwidth_hz,10e9);
end

function testWaveformPresetRetainsSelectedScope(testCase)
[root,~]=fixture(testCase,'DSOZ592A');
controller=radarlab.Controller(root);
verifyEqual(testCase,controller.Config.scope_model,'DSOZ592A');
path=fullfile(fileparts(root),'legacy_waveform.json');
cfg=radarlab.defaults();cfg.mode='CW';cfg.f0_hz=100e6;cfg.f1_hz=100e6;
files=radarlab.ConfigStore(root);
files.save(path,cfg,controller.DataRoot);
controller.loadConfig(path);
verifyEqual(testCase,controller.Config.mode,'CW');
verifyEqual(testCase,controller.Config.scope_model,'DSOZ592A');
verifyEqual(testCase,controller.Config.scope_host,'192.0.2.11');
verifyEqual(testCase,controller.Config.scope_trigger_source,'AUX');
end

function testClosingOpenSessionPreservesExternalSelection(testCase)
[root,file]=fixture(testCase,'UXR0134A');
controller=radarlab.Controller(root);
doc=jsondecode(fileread(file));doc.active.scope='DSOZ592A';
radarlab.AtomicFile.writeJson(file,doc);
controller.saveSession(controller.Config,struct());
after=jsondecode(fileread(file));
verifyEqual(testCase,after.active.scope,'DSOZ592A');
next=radarlab.Controller(root);
verifyEqual(testCase,next.Config.scope_model,'DSOZ592A');
end

function testScopeDialogAppliesBothInstrumentProfiles(testCase)
[root,file]=fixture(testCase,'UXR0134A');
previous=path;
testCase.addTeardown(@()path(previous));
cap=radarlab.capabilities(root);
driver=OfflineHostDriver(root,OfflineFpgaTransport(cap.expected_build_id32));
app=radarlab.open(root,driver);
testCase.addTeardown(@()delete(app.Figure));
editor=app.OpenInstruments();
verifyEqual(testCase,editor.Groups.scope.Profile.ItemsData,{'UXR0134A','DSOZ592A'});
for model={'DSOZ592A','UXR0134A'}
    editor.SelectProfile('scope',model{1});
    editor.Apply();
    cfg=app.Controller.Config;
    verifyEqual(testCase,cfg.scope_model,model{1});
    saved=radarlab.InstrumentConfig.read(file);
    verifyEqual(testCase,saved.active.scope,model{1});
    verifyEqual(testCase,numel(app.ScopeControls.TriggerChannel.Items),cfg.scope_channel_count+1);
    verifyEmpty(testCase,driver.Peer.Events);
end
end

function testUnknownSelectionBlocksScopeConnection(testCase)
[root,~]=fixture(testCase,'unknown_model');
cap=radarlab.capabilities(root);
driver=OfflineHostDriver(root,OfflineFpgaTransport(cap.expected_build_id32));
controller=radarlab.Controller(root,driver);
verifyEqual(testCase,controller.State.scope,'CONFIG_ERROR');
verifyError(testCase,@()controller.connectScope(),'Radar:InstrumentConfig');
verifyEmpty(testCase,driver.Peer.Events);
end

function [root,file]=fixture(testCase,selected)
folder=testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
root=fullfile(folder.Folder,'app');mkdir(root);
source=radarlab.Paths.get(testCase.TestData.root);
manifest=jsondecode(fileread(source.manifest));
for name=reshape(fieldnames(manifest.paths),1,[])
    key=name{1};manifest.paths.(key)=source.(key);
end
manifest.paths.app_dir=root;
manifest.paths.user_config_file=fullfile(root,'user_platform.json');
manifest.paths.instruments_config_file=fullfile(root,'instruments.json');
manifest.paths.log_dir=fullfile(folder.Folder,'logs');
manifest.paths.data_dir=fullfile(folder.Folder,'data');
radarlab.AtomicFile.writeJson(fullfile(folder.Folder,'paths.json'),manifest);
fpga=struct('id','current_fpga','label','FPGA','settings',struct('fpga_model','RFSoC', ...
    'fpga_driver','lab2_cwq2','fpga_host','192.168.1.10','fpga_port',5001,'fpga_timeout_s',5));
uxr=struct('id','UXR0134A','label','UXR0134A','settings', ...
    struct('scope_model','UXR0134A','scope_host','192.0.2.10','scope_serial','TEST_UXR'));
dsoz=struct('id','DSOZ592A','label','DSOZ592A','settings', ...
    struct('scope_model','DSOZ592A','scope_host','192.0.2.11','scope_serial','TEST_DSOZ', ...
    'scope_sample_rate_hz',40e9,'scope_range_s',60e-6,'scope_capture_ch2',true));
doc=struct('schema_version',1,'active',struct('fpga','current_fpga','scope',selected), ...
    'profiles',struct('fpga',fpga,'scope',[uxr dsoz]));
file=manifest.paths.instruments_config_file;
radarlab.AtomicFile.writeJson(file,doc);
end
