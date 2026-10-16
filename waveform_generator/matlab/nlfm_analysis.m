function r = nlfm_analysis(d,cfg)
%NLFM_ANALYSIS 只评价实测 STFT 频率轨迹与指定理想 NLFM 曲线的吻合程度。
% 默认二次频率 f=f0+(f1-f0)*((t-origin)/T)^2；不拟合/移动理想曲线。
% 可提供 cfg.idealFrequencyFcn，输入为仪器时间(s)，输出理想 RF 频率(Hz)。
B=abs(cfg.stop_MHz-cfg.start_MHz)*1e6;
validateattributes(cfg.duration_us,{'numeric'},{'scalar','finite','positive'});
assert(B>0 && max(cfg.start_MHz,cfg.stop_MHz)*1e6<d.fs/2,'理想频率必须位于采样 Nyquist 范围内。');
validateattributes(cfg.edgeFraction,{'numeric'},{'scalar','>=',0,'<',0.5});
p=struct('WindowSamples',cfg.stftWindow,'NFFT',cfg.stftNFFT,'OverlapSamples',cfg.stftOverlap, ...
    'DisplayBand_hz',sort([cfg.start_MHz cfg.stop_MHz])*1e6+[-1 1]*0.05*B);
track=scope_stft_track(d,p);trim=floor(numel(track.time_s)*cfg.edgeFraction);
keep=trim+1:numel(track.time_s)-trim;assert(numel(keep)>=3,'保留 STFT 时间帧不足。');
t=track.time_s(keep);observed=track.frequency_hz(keep);
if isempty(cfg.idealFrequencyFcn)
    ideal=cfg.start_MHz*1e6+(cfg.stop_MHz-cfg.start_MHz)*1e6* ...
        ((t-cfg.origin_us*1e-6)/(cfg.duration_us*1e-6)).^2;
    definition='f0 + (f1-f0)*((t-origin)/T)^2';
else
    ideal=cfg.idealFrequencyFcn(t);ideal=ideal(:);definition='user supplied fixed idealFrequencyFcn(t_s)';
end
assert(numel(ideal)==numel(t) && all(isfinite(ideal)) && isreal(ideal),'理想函数输出须为同长度、有限实数频率。');
assert(all(ideal>=0 & ideal<d.fs/2),'理想频率曲线超出实数采样的正频率 Nyquist 范围。');
errorHz=observed-ideal;rmse=sqrt(mean(errorHz.^2));sst=sum((ideal-mean(ideal)).^2);
assert(sst>0,'理想 NLFM 曲线不能是常数。');
r=struct('time_s',t,'measured_frequency_hz',observed,'ideal_frequency_hz',ideal, ...
    'frequency_error_hz',errorHz,'rmse_hz',rmse,'max_error_hz',max(abs(errorHz)), ...
    'nrmse_percent',100*rmse/B,'r_squared',1-sum(errorHz.^2)/sst, ...
    'ideal_definition',definition,'edge_fraction',cfg.edgeFraction, ...
    'window_samples',track.window_samples,'nfft',track.nfft,'fft_bin_hz',track.fft_bin_hz, ...
    'spectrogram_time_s',track.time_s,'spectrogram_frequency_hz',track.spectrogram_frequency_hz, ...
    'spectrogram_relative_db',track.spectrogram_relative_db);
fprintf('NLFM 曲线吻合度：RMSE %.3f kHz（带宽的 %.6f %%），最大误差 %.3f kHz，R² %.9f\n', ...
    r.rmse_hz/1e3,r.nrmse_percent,r.max_error_hz/1e3,r.r_squared);
end
