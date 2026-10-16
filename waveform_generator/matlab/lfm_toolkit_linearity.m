function r = lfm_toolkit_linearity(d,cfg)
% 实际调用工具包 lfmLinearitySTFT；分块只为限制 STFT 矩阵内存。
n=numel(d.voltage);L=2^nextpow2(max(64,floor(n/500)));
nfft=2^nextpow2(max(64,floor(n/100)));overlap=floor(L/2);
assert(L<=n,'记录太短，无法使用工具包默认 STFT 参数。');
starts=1:L-overlap:n-L+1;t=zeros(numel(starts),1);track=t;
f0=cfg.start_MHz*1e6;B=(cfg.stop_MHz-cfg.start_MHz)*1e6;T=cfg.duration_us*1e-6;
for j=1:32:numel(starts)
    frames=j:min(j+31,numel(starts));first=starts(frames(1));last=starts(frames(end))+L-1;
    blockTime=d.t0+(first-1)/d.fs;
    [~,err,localTime]=lfmLinearitySTFT(double(d.voltage(first:last)),d.fs,f0,B,T, ...
        'Window',kaiser(L,6),'NFFT',nfft,'Noverlap',overlap, ...
        'EdgeFraction',0,'RefLine','ideal','Delay',cfg.origin_us*1e-6-blockTime);
    t(frames)=localTime+blockTime;
    track(frames)=err+f0+B/T*(t(frames)-cfg.origin_us*1e-6);
end
trim=floor(numel(t)*0.05);keep=trim+1:numel(t)-trim;t=t(keep);track=track(keep);
reference=polyval(polyfit(t,track,1),t);err=track-reference;
r=struct('linearity',max(abs(err))/abs(B),'max_error_hz',max(abs(err)), ...
    'rms_error_hz',sqrt(mean(err.^2)),'time_s',t,'frequency_hz',track, ...
    'reference_hz',reference,'error_hz',err,'window_samples',L,'nfft',nfft);
fprintf('STFT 线性度 %.6g（%.6f %%），最大残差 %.3f kHz\n',r.linearity,100*r.linearity,r.max_error_hz/1e3);
end
