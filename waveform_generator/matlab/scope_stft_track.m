function r = scope_stft_track(d,p)
%SCOPE_STFT_TRACK 原始实数电压 -> STFT 谱峰轨迹，LFM/NLFM 共用。
% Kaiser beta=6，单边谱全局峰，dB 抛物线插值；绘图可抽频率点，指标不抽点。
n=numel(d.voltage);L=p.WindowSamples;nfft=p.NFFT;overlap=p.OverlapSamples;
if isempty(L),L=2^nextpow2(max(64,floor(n/500)));end
if isempty(nfft),nfft=2^nextpow2(max(64,floor(n/100)));end
if isempty(overlap),overlap=floor(L/2);end
validateattributes(L,{'numeric'},{'scalar','integer','>=',3,'<=',n});
validateattributes(nfft,{'numeric'},{'scalar','integer','>=',L});
validateattributes(overlap,{'numeric'},{'scalar','integer','>=',0,'<',L});
w=kaiser(L,6);starts=1:L-overlap:n-L+1;f=(0:floor(nfft/2))'*d.fs/nfft;
track=zeros(numel(starts),1);t=d.t0+(starts(:)-1+L/2)/d.fs;
bins=find(f>=p.DisplayBand_hz(1) & f<=p.DisplayBand_hz(2));
assert(~isempty(bins),'绘图频带不在 STFT 正频率范围内。');
show=unique(round(linspace(1,numel(bins),min(2048,numel(bins)))));
bins=bins(show);image=zeros(numel(bins),numel(starts),'single');
for j=1:numel(starts)
    ix=starts(j):starts(j)+L-1;
    z=fft(double(d.voltage(ix)).*w,nfft);a=abs(z(1:numel(f)));
    [~,k]=max(a);delta=0;
    if k>1 && k<numel(f)
        db=20*log10(a(k-1:k+1));den=db(1)-2*db(2)+db(3);
        if den<0,delta=max(-0.5,min(0.5,0.5*(db(1)-db(3))/den));end
    end
    track(j)=f(k)+delta*d.fs/nfft;
    image(:,j)=20*log10(max(a(bins),realmin));
end
r=struct('time_s',t,'frequency_hz',track,'window_samples',L,'nfft',nfft, ...
    'overlap_samples',overlap,'fft_bin_hz',d.fs/nfft, ...
    'spectrogram_frequency_hz',f(bins),'spectrogram_relative_db',image-max(image(:)));
end
