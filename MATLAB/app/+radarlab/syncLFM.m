function c=syncLFM(c,origin)
% Shared LFM target; compensation channel-specific controls remain explicit.
if ~strcmp(c.mode,'LFM'),return,end
switch origin
 case 'basic'
  if strcmp(c.frequency_input,'RF')
   c.stitch_start_mhz=c.f0_hz/1e6;c.stitch_stop_mhz=c.f1_hz/1e6;
   c.comp_rf_auto=true;
  end
  c.comp_rf_duration_s=c.pulse_s;
 case 'comp'
  c.f0_hz=c.stitch_start_mhz*1e6;c.f1_hz=c.stitch_stop_mhz*1e6;
  if min([c.stitch_start_mhz c.stitch_stop_mhz])>=6500,c.frequency_input='RF';else,c.frequency_input='DAC';end
  c.pulse_s=c.comp_rf_duration_s;
 otherwise,error('Radar:Sync','Unknown LFM synchronization origin');
end
end
