function s=dual_lo_rf_profile(kind)
% New chassis: two Nyq1 DACs, upper sidebands of 6.05 and 8.55 GHz.
s=waveform_config('defaults','lfm');s.stitch_enabled=false;s.compensation_enabled=false;s.quality_file='';s.pri_us=1000;
s.channels={'LFM',450,2950,500,0,1,0,0,0,1,true;'LFM',450,2950,500,500,1,0,0,0,1,true};
s.scope_timeout_s=120;s.scope_channels=[1 4];s.scope_expected_serial='MY59180126';
if strcmp(kind,'nlfm')
 s.experiment='nlfm';s.channels(:,1)={'NLFM';'NLFM'};s.channels(:,5)={0;0};
 s.global_nlfm_duration_us=500;s.global_nlfm_rf_mapping=struct('lo_hz',[6.05e9 8.55e9],'start_hz',6.5e9,'stop_hz',11.5e9,'seam_hz',9e9);
 duration=500e-6;scale=60e-6;
else,duration=1e-3;scale=110e-6;
end
s.scope_settings=struct('timebase_scale_s',scale,'timebase_position_s',duration/2, ...
 'channels',struct('channel',{1,4},'display',{true,true},'scale_v',{.05,.05},'offset_v',{0,0},'coupling',{'DC50','DC50'}), ...
 'trigger',struct('source','CHANnel4','slope','NEGative','level_v',-.02,'sweep','TRIGgered'), ...
 'raw_acquisition',true,'sample_rate_hz',64e9,'acquire_points',ceil(scale*10*64e9));
end

