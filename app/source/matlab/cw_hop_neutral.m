function neutral=cw_hop_neutral(cfg)
% Independent zero-amplitude baseband plan clears retained QUALITY enables.
% Never inherit RF frequency, pulse timing, mapping or H from a previous page.
neutral=cfg;
for name={'cw_sequence','quality','stitch','mapping'}
 if isfield(neutral,name{1}),neutral=rmfield(neutral,name{1});end
end
neutral.mode='LFM_QUALITY';neutral.compensation=false;neutral.dac.nyquist=[1 1];
neutral.pri_us=10;
for k=1:2
 neutral.ch(k).kind='CW';neutral.ch(k).enabled=(k==1);
 neutral.ch(k).start_MHz=1000;neutral.ch(k).stop_MHz=1000;
 neutral.ch(k).width_us=1;neutral.ch(k).delay_us=0;
 neutral.ch(k).amplitude=0;neutral.ch(k).phase_deg=0;
 neutral.ch(k).advance_ps=0;neutral.ch(k).phase_trim_deg=0;
end
neutral.ui=struct('plot',false,'verbose',false);
end
