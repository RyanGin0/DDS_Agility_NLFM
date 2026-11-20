function tests=test_gui_callbacks
tests=functiontests(localfunctions);
end

function testPreviewAndRefreshAfterWaveformChanges(testCase)
root=fileparts(fileparts(mfilename('fullpath')));
appRoot=fullfile(root,'MATLAB','app');
previous=path;
testCase.addTeardown(@()path(previous));
addpath(fullfile(root,'tests'),appRoot,fullfile(appRoot,'source','matlab'));
cap=radarlab.capabilities(appRoot);
driver=OfflineHostDriver(appRoot,OfflineFpgaTransport(cap.expected_build_id32));
app=radarlab.open(appRoot,driver);
testCase.addTeardown(@()delete(app.Figure));
controller=app.Controller;

for mode={'CW','LFM','NLFM','LFM','CW','NLFM'}
    cfg=controller.Config;
    cfg.mode=mode{1};cfg.frequency_input='RF';
    cfg.f0_hz=9.35e9;cfg.f1_hz=10.15e9;cfg.pulse_s=6e-6;cfg.pri_s=18e-6;
    cfg.compensation_enabled=false;cfg.stitch_enabled=false;cfg.lfm_custom_channels=false;
    controller.edit(cfg);
    lastwarn('');
    button=app.Buttons.preview;
    feval(button.ButtonPushedFcn,button,[]);
    drawnow
    [message,identifier]=lastwarn;
    verifyFalse(testCase,contains(identifier,'onCleanup') || contains(message,'radarlab.open/refresh'),message);
    verifyEqual(testCase,controller.State.config,'COMPILED',controller.LastError);
    verifyEqual(testCase,button.Enable,matlab.lang.OnOffSwitchState.on);
    app.Refresh();
end
end
