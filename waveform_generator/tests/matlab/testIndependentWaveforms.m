function tests=testIndependentWaveforms
tests=functiontests(localfunctions);
end
function setupOnce(t)
t.TestData.root=fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(fullfile(t.TestData.root,'matlab'));
end
function testRemovedModeCannotCompileOrSelect(t)
cfg=waveform.example('NLFM_DEMO');cfg.mode='AGILE';
verifyError(t,@()waveform.compile(cfg),'Waveform:RemovedMode');
verifyError(t,@()waveform_config('defaults','agile'),'DDSPanel:Mode');
verifyError(t,@()waveform.example('AGILE'),'Waveform:Mode');
end
function testSelectorsRejectedBeforeNetwork(t)
for op={'switch','switch_profile','switch_group','measure_switch','arm','disarm'}
 verifyError(t,@()waveform_controller(op{1},struct()),'DDSLab:RemovedMode');
end
for op={'switch_profile','switch_group','measure_switch','arm','disarm'}
 verifyError(t,@()waveform.run(struct('operation',op{1})),'Waveform:RemovedMode');
end
end
function testIndependentPresetsAndPreview(t)
for kind={'nlfm','lfm'}
 cfg=waveform_controller('preset',kind{1});cfg.compensation=false;cfg.ui=struct('plot',false,'verbose',false);
 verifyFalse(t,isfield(cfg,'agile'));
 out=waveform_controller('preview',cfg);verifyEqual(t,height(out.parameters),2);
 verifyEqual(t,[out.preview.profiles.sample_count],[3200000 3200000]);
end
end
function testConfigurationFilesKeepNormalAndCwParameters(t)
s=waveform_config('defaults','nlfm');
verifyFalse(t,isfield(s,'agile_channels'));
s.cw_sequence=struct('rf_GHz',[7 8 10],'hop_mode','random','random_seed',uint32(73));
for ext={'.json','.mat'}
 path=[tempname ext{1}];cleanup=onCleanup(@()delete(path));
 waveform_config_tools('save',s,path);r=waveform_config_tools('load',path);
 verifyEqual(t,r.channels,s.channels);
 verifyEqual(t,cw_hop_plan(r.cw_sequence),cw_hop_plan(s.cw_sequence));
 clear cleanup
end
end
function testLegacyGroupConfigRejected(t)
s=waveform_config('defaults','nlfm');s.experiment='agile';
config=struct('schema','DDS-PANEL-CONFIG-2','settings',s);
path=[tempname '.mat'];cleanup=onCleanup(@()delete(path));save(path,'config');
verifyError(t,@()waveform_config_tools('load',path),'DDSPanel:Mode');
end
function testAdvancedPanelHasOnlyNormalAndFrequencyHopControls(t)
app=waveform_advanced_panel(t.TestData.root);cleanup=onCleanup(@()delete(app.Figure));app.Figure.Visible='off';
verifyEqual(t,app.Mode.ItemsData,{'nlfm','lfm'});
verifyFalse(t,isfield(app,'ArmButton'));verifyFalse(t,isfield(app,'AgileChannels'));
s=app.Settings();verifyFalse(t,isfield(s,'agile_channels'));
app.ApplySettings(s);
app.Preview();normal=app.Result();verifyEqual(t,normal.state,'LOCAL');
q=struct('rf_GHz',[7 10],'hop_mode','random','random_seed',uint32(73));
app.CWSequence.Apply(q);r=app.CWSequence.Execute('preview');verifyEqual(t,r.plan.hop_mode,'random');
app.Editor.Channel.Value=2;app.Editor.Channel.ValueChangedFcn([],[]);
after=app.Settings();verifyEqual(t,after.channels,s.channels);
end
