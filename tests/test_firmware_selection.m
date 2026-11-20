function tests=test_firmware_selection
tests=functiontests(localfunctions);
end

function setup(testCase)
repo=fileparts(fileparts(mfilename('fullpath')));
root=fullfile(repo,'MATLAB','app');previous=path;
addpath(fullfile(repo,'tests'),root,fullfile(root,'source','matlab'));
testCase.addTeardown(@()path(previous));
testCase.TestData.root=root;
clear waveform_controller cw_hop_control
end

function testJtagSelectionMatchesCandidate(testCase)
root=profileFixture(testCase,'jtag_20261120');
cap=radarlab.capabilities(root);
verifyEqual(testCase,cap.selected_firmware,'jtag_20261120');
verifyEqual(testCase,cap.expected_build_id32,uint32(hex2dec('88FF40F6')));
peer=OfflineFpgaTransport(hex2dec('88FF40F6'));
driver=OfflineHostDriver(root,peer);
[settings,device]=radarlab.settings(radarlab.defaults(),root);
verifyEqual(testCase,device.fpga.expected_build_id,peer.BuildId);
receipt=driver.connectFpga(settings);
hello=receipt.steps{1}.hello;
verifyEqual(testCase,hello.build_id,peer.BuildId);
verifyFalse(testCase,hello.bitstream_verified);
verifyEqual(testCase,peer.Events,{'hello','status'});
end

function testSwitchToQspiAndRejectCandidate(testCase)
root=profileFixture(testCase,'legacy_qspi');
legacy=uint32(hex2dec('187D9B3C'));
cap=radarlab.capabilities(root);
verifyEqual(testCase,cap.expected_build_id32,legacy);
settings=radarlab.settings(radarlab.defaults(),root);
peer=OfflineFpgaTransport(hex2dec('88FF40F6'));
driver=OfflineHostDriver(root,peer);
try
    driver.connectFpga(settings);
    assertFail(testCase,'Different PS build was accepted');
catch failure
    verifyEqual(testCase,failure.identifier,'Waveform:Firmware');
    verifyTrue(testCase,contains(failure.message,'0x88FF40F6'));
    verifyTrue(testCase,contains(failure.message,'0x187D9B3C'));
end
verifyEqual(testCase,peer.Events,{'hello'});
verifyFalse(testCase,driver.Adapter.Connected);
peer.BuildId=legacy;
receipt=driver.connectFpga(settings);
verifyEqual(testCase,receipt.steps{1}.hello.build_id,legacy);
end

function testAlreadyCompiledPlanCannotCrossFirmwareProfile(testCase)
root=profileFixture(testCase,'jtag_20261120');
cfg=radarlab.defaults();
cfg.mode='CW';cfg.f0_hz=100e6;cfg.f1_hz=100e6;cfg.pulse_s=1e-6;cfg.pri_s=10e-6;
compiled=radarlab.compile(cfg,root);
peer=OfflineFpgaTransport(hex2dec('88FF40F6'));
driver=OfflineHostDriver(root,peer);
driver.connectFpga(radarlab.settings(cfg,root));
unbound=compiled;unbound.cfg.fpga=rmfield(unbound.cfg.fpga,'expected_build_id');
verifyError(testCase,@()driver.preload(unbound),'Waveform:BuildIdentity');
compiled.cfg.fpga.expected_build_id=uint32(hex2dec('187D9B3C'));
verifyError(testCase,@()driver.preload(compiled),'RadarLab:FirmwareProfile');
verifyEqual(testCase,peer.Events,{'hello','status'});
end

function testExistingDraftDoesNotSelectHardware(testCase)
root=profileFixture(testCase,'jtag_20261120');
files=radarlab.Paths.get(root);
config=radarlab.ConfigStore(root);
saved=config.load(fullfile(files.presets_dir,'current_lfm_compensation.json'));
verifyEqual(testCase,saved.compatible_build,'0x187D9B3C');
verifyEqual(testCase,saved.config.expected_build_id,'0x88FF40F6');
verifyTrue(testCase,saved.config.compensation_enabled);
end

function testInvalidProfileSelectionFailsClosed(testCase)
root=profileFixture(testCase,'missing_version');
verifyError(testCase,@()radarlab.capabilities(root),'RadarLab:Capabilities');
end

function testLegacySingleIdentityFileStillLoads(testCase)
root=profileFixture(testCase,'legacy_qspi');
file=radarlab.Paths.get(root).capabilities_file;
cap=jsondecode(fileread(file));legacy=cap.firmware_versions.legacy_qspi;
cap=rmfield(cap,{'selected_firmware','firmware_versions'});
cap.expected_build_id=legacy.expected_build_id;cap.build_status=legacy.build_status;
radarlab.AtomicFile.writeJson(file,cap);
resolved=radarlab.capabilities(root);
verifyEqual(testCase,resolved.expected_build_id,'0x187D9B3C');
verifyEqual(testCase,resolved.selected_firmware,'legacy');
end

function testOpenAppRequiresRestartWhenSelectionChanges(testCase)
root=profileFixture(testCase,'jtag_20261120');
peer=OfflineFpgaTransport(hex2dec('88FF40F6'));
driver=OfflineHostDriver(root,peer);
controller=radarlab.Controller(root,driver);
controller.connectFpga();
file=radarlab.Paths.get(root).capabilities_file;
cap=jsondecode(fileread(file));cap.selected_firmware='legacy_qspi';
radarlab.AtomicFile.writeJson(file,cap);
verifyError(testCase,@()controller.preview(),'Radar:FirmwareProfileChanged');
verifyError(testCase,@()controller.connectFpga(),'Radar:FirmwareProfileChanged');
verifyEqual(testCase,peer.Events,{'hello','status'});
controller.stop(); % Retain the last verified firmware identity for STOP.
verifyEqual(testCase,controller.State.output,'STOPPED');
verifyEqual(testCase,peer.Events{end},'status');
verifyTrue(testCase,any(strcmp(peer.Events,'stop')));
end

function testSelectionChangeDuringScopeArmPreventsStart(testCase)
root=profileFixture(testCase,'jtag_20261120');
peer=OfflineFpgaTransport(hex2dec('88FF40F6'));
fpga=OfflineHostDriver(root,peer);
driver=struct('connectFpga',@(settings)fpga.connectFpga(settings), ...
    'connectScope',@(~)struct(), 'preload',@(plan)fpga.preload(plan), ...
    'start',@()fpga.start(),'stop',@()fpga.stop(), ...
    'applyScope',@scopeReceipt,'armScope',@switchProfile, ...
    'scopeComplete',@()error('Test:UnexpectedStart','Capture advanced past arm'));
controller=radarlab.Controller(root,driver);
cfg=controller.Config;
cfg.mode='CW';cfg.f0_hz=100e6;cfg.f1_hz=100e6;cfg.pulse_s=1e-6;cfg.pri_s=10e-6;
controller.edit(cfg);controller.connectAll();controller.preview();controller.preload();
before=numel(peer.Events);
controller.capture(true);
actions=peer.Events(before+1:end);
verifyFalse(testCase,any(strcmp(actions,'start')));
verifyTrue(testCase,any(strcmp(actions,'stop')));
verifyEqual(testCase,controller.State.output,'STOPPED');
verifyEqual(testCase,controller.State.capture,'FAILED');

    function reply=scopeReceipt(settings)
        actual=settings.scope_settings;
        actual.acquire_points=4800;actual.acquire_points_auto=true;
        reply=struct('settings',actual);
    end
    function switchProfile(~)
        file=radarlab.Paths.get(root).capabilities_file;
        cfg=jsondecode(fileread(file));cfg.selected_firmware='legacy_qspi';
        radarlab.AtomicFile.writeJson(file,cfg);
    end
end

function root=profileFixture(testCase,selection)
folder=testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
root=fullfile(folder.Folder,'app');mkdir(root);
sourceRoot=testCase.TestData.root;
sourcePaths=radarlab.Paths.get(sourceRoot);
manifest=jsondecode(fileread(sourcePaths.manifest));
names=fieldnames(manifest.paths);
for k=1:numel(names),name=names{k};manifest.paths.(name)=sourcePaths.(name);end
manifest.paths.app_dir=root;
manifest.paths.capabilities_file=fullfile(root,'firmware_capabilities.json');
manifest.paths.log_dir=fullfile(folder.Folder,'logs');
manifest.paths.data_dir=fullfile(folder.Folder,'data');
manifest.paths.user_config_file=fullfile(folder.Folder,'user_platform.json');
cap=jsondecode(fileread(sourcePaths.capabilities_file));
cap.selected_firmware=selection;
radarlab.AtomicFile.writeJson(fullfile(folder.Folder,'paths.json'),manifest);
radarlab.AtomicFile.writeJson(manifest.paths.capabilities_file,cap);
end
