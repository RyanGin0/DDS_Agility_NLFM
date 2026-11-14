function c=mapCompRF(c)
% Explicit RF-driven LFM allocation; no hardware or model extrapolation.
cap=radarlab.capabilities();
a=c.stitch_start_mhz*1e6;b=c.stitch_stop_mhz*1e6;T=c.comp_rf_duration_s;
validateattributes([a b],{'numeric'},{'finite','>=',cap.rf_band_hz(1),'<=',cap.rf_band_hz(2)});
validateattributes(T,{'numeric'},{'scalar','finite','positive','<=',cap.pri_max_s});
assert(a~=b,'Radar:CompRF','LFM起止频率不能相同，点频请使用CW');
if ~(min(a,b)<cap.rf_split_hz && max(a,b)>cap.rf_split_hz)
 channel=1+(min(a,b)>=cap.rf_split_hz);lo=cap.rf_lo_hz;rows=c.compensation_channels;
 placeholder=min(1,T*1e6);base=cap.rf_dac_band_hz(1)/1e6;
 rows(:,[1 2 3 4 5 10 11])={'LFM',base,base,placeholder,0,1,false;'LFM',base,base,placeholder,0,1,false};
 rows(channel,[1 2 3 4 5 10 11])={'LFM',(a-lo(channel))/1e6,(b-lo(channel))/1e6,T*1e6,0,1,true};
 assert(T<=cap.pulse_max_s,'Radar:CompRF','单路脉宽不得超过500us');
 c.compensation_channels=rows;c.lfm_custom_channels=true;c.stitch_enabled=false;c.comp_rf_auto=true;c.pri_s=max(c.pri_s,T);return
end
c.pri_s=max(c.pri_s,T); % RF allocation fits the pulse; GUI displays the resulting PRI.
N=round(T*cap.sample_rate_hz);n=ceil(N*(cap.rf_split_hz-a)/(b-a));cut=n/cap.sample_rate_hz;T=N/cap.sample_rate_hz;c.pri_s=max(c.pri_s,T);
first=1+(a>cap.rf_split_hz);second=3-first;rows=c.compensation_channels;lo=cap.rf_lo_hz/1e6;
rows(first,[1 2 3 4 5 10 11])={'LFM',a/1e6-lo(first),cap.rf_split_hz/1e6-lo(first),cut*1e6,0,1,true};
rows(second,[1 2 3 4 5 10 11])={'LFM',cap.rf_split_hz/1e6-lo(second),b/1e6-lo(second),(T-cut)*1e6,cut*1e6,1,true};
assert(all(cell2mat(rows(:,4))<=cap.pulse_max_s*1e6),'Radar:CompRF','自动分配后某一路超过500us，请减小总脉宽');
c.compensation_channels=rows;c.lfm_custom_channels=true;c.stitch_enabled=false;c.comp_rf_auto=true;
end
