function out = lfm_analysis(action, data, cfg)
%LFM_ANALYSIS LFM 指标计算。配合工作区 demo_scope_analysis.m 分节使用。
% prepare: 原始 MAT 的指定通道/完整时间段 -> 解析信号及理想参考。
% compression / linearity / flatness / sfdr: 各自独立计算，不操作设备。
% PSLR = 20log10(最大旁瓣/主峰)，因此通常为负值。
switch lower(action)
    case 'prepare'
        out = prepare(data,cfg);
    case 'compression'
        out = compression(data,cfg);
    case 'linearity'
        out = lfm_linearity_stft(data,cfg);
    case 'linearity_dechirp'
        out = linearity(data,cfg);
    case 'flatness'
        out = flatness(data,cfg);
    case 'sfdr'
        out = localSfdr(data,cfg);
    otherwise
        error('LFM:Action','未知分析动作：%s',action);
end
end

function d = prepare(path,cfg)
validateattributes(cfg.duration_us,{'numeric'},{'scalar','finite','positive'});
assert(cfg.start_MHz>0 && cfg.stop_MHz>0 && cfg.start_MHz~=cfg.stop_MHz,'需要非零带宽 LFM。');
% v7.3 直接读取指定通道、指定时间段，避免加载 GB 级的其他通道/原始码。
if H5F.is_hdf5(path)
    file = H5F.open(path); clean = onCleanup(@()H5F.close(file));
    ds = H5D.open(file,'/capture/channels');
    refs = H5D.read(ds); H5D.close(ds); name = '';
    for j=1:size(refs,2)
        obj=H5R.dereference(file,'H5R_OBJECT',refs(:,j));
        group=H5I.get_name(obj);H5O.close(obj);
        if double(h5read(path,[group '/channel']))==cfg.channel, name=group;break;end
    end
    assert(~isempty(name),'LFM:Channel','文件没有 CH%d。',cfg.channel);
    fs=1/double(h5read(path,[name '/axis_interval_s']));
    info=h5info(path,[name '/time_s']);total=prod(info.Dataspace.Size);
    first=double(h5read(path,[name '/time_s'],[1 1],[1 1]));
    count=round(cfg.duration_us*1e-6*fs);
    start=ceil((cfg.origin_us*1e-6-first)*fs-1e-5)+1;
    assert(start>=1 && start+count-1<=total,'LFM:Coverage','采集未覆盖指定完整 LFM 时间段。');
    raw=h5read(path,[name '/voltage_v'],[start 1],[count 1]);v=single(raw(:));clear raw
    t0=double(h5read(path,[name '/time_s'],[start 1],[1 1]));
    last=double(h5read(path,[name '/time_s'],[start+count-1 1],[1 1]));
    assert(abs(last-t0-(count-1)/fs)<1e-12,'LFM:Sampling','采集时间轴与采样间隔不符。');
    clear clean
else
    s=load(path,'capture');ids=cellfun(@(x)x.channel,s.capture.channels);
    j=find(ids==cfg.channel,1);assert(~isempty(j),'指定通道不存在。');c=s.capture.channels{j};
    fs=1/median(diff(c.time_s));first=c.time_s(1);count=round(cfg.duration_us*1e-6*fs);
    start=ceil((cfg.origin_us*1e-6-first)*fs-1e-5)+1;
    assert(start>=1 && start+count-1<=numel(c.time_s),'采集未覆盖完整目标时间段。');
    v=single(c.voltage_v(start:start+count-1));v=v(:);t0=c.time_s(start);
end
assert(all(isfinite(v)) && count>=32,'无效采集电压或样本过少。');
assert(max(cfg.start_MHz,cfg.stop_MHz)*1e6<fs/2,'目标频率超出采样 Nyquist 范围。');
% 原采样率解析信号：只去除实数信号的负频率镜像，不裁掉正频率杂散。
x=fft(v); n=numel(v); x(2:ceil(n/2))=2*x(2:ceil(n/2));x(floor(n/2)+2:end)=0;
iq=ifft(x);clear x
reference=zeros(n,1,'single');
for a=1:1048576:n
    ix=a:min(n,a+1048575);
    u=t0-cfg.origin_us*1e-6+(ix(:)-1)/fs;
    phase=2*pi*(cfg.start_MHz*1e6*u+0.5*slope(cfg)*u.^2);
    reference(ix)=exp(1i*phase); % 相位先以 double 计算，再存 single，避免高 RF 相位精度损失。
end
d=struct('file',char(path),'channel',cfg.channel,'fs',fs,'t0',t0, ...
    'voltage',v,'iq',iq,'reference',reference,'config',cfg, ...
    'sample_count',n,'processing','native samples; analytic FFT; single storage, double phase', ...
    'hardware_or_rf_acceptance',false);
fprintf('CH%d，%d 原始点，%.3f GSa/s，时间 %.6f 至 %.6f us\n', ...
    cfg.channel,n,fs/1e9,t0*1e6,(t0+(n-1)/fs)*1e6);
end

function r = compression(d,cfg)
assert(abs(cfg.stop_MHz-cfg.start_MHz)*cfg.duration_us>=1000, ...
    'LFM:TimeBandwidth','当前首零点规则适用于时间带宽积 >=1000 的 LFM。');
n=numel(d.iq); nfft=2^nextpow2(2*n-1); X=fft(d.iq,nfft);
r=struct; windows={'rectangular','taylor30'};
for k=1:2
    if k==1, w=ones(n,1,'single');coeff=[];
    else, [w,coeff]=taylor30(n);end
    % 线性卷积，参考由目标生成；不是实测波形的自相关。
    h=conj(flipud(d.reference.*w));clear w
    H=fft(h,nfft);clear h
    H=X.*H; y=ifft(H);clear H
    a=abs(y(1:2*n-1));clear y
    [main,peak]=max(a); B=abs(cfg.stop_MHz-cfg.start_MHz)*1e6;
    guard=max(1,round(firstNull(coeff)*d.fs/B));
    left=max(1,peak-guard);right=min(numel(a),peak+guard);
    assert(left>1 && right<numel(a),'脉压主峰位于边界，无法确定旁瓣。');
    side=max(max(a(1:left-1)),max(a(right+1:end)));
    ix=max(1,peak-20*guard):min(numel(a),peak+20*guard);
    value=struct('pslr_db',20*log10(double(side)/double(main)), ...
        'peak_lag_s',(peak-n)/d.fs,'mainlobe_halfwidth_s',guard/d.fs, ...
        'delay_s',(ix(:)-n)/d.fs,'relative_db',20*log10(max(double(a(ix))/double(main),realmin)), ...
        'mainlobe_rule','fixed ideal-window first null; centered on measured peak', ...
        'sidelobe_search','all other linear-correlation lags');
    r.(windows{k})=value;
    fprintf('%s PSLR = %.3f dB；主瓣半宽 %.3f ns；峰值延迟 %.3f ns\n', ...
        windows{k},value.pslr_db,value.mainlobe_halfwidth_s*1e9,value.peak_lag_s*1e9);
    clear a
end
end

function r = linearity(d,cfg)
L=cfg.demodSamples; validateattributes(L,{'numeric'},{'scalar','integer','>=',32});
assert(L<=numel(d.iq),'解调窗口超过脉冲长度。');
hop=max(1,floor(L/8)); starts=1:hop:numel(d.iq)-L+1;
w=0.5-0.5*cos(2*pi*(0:L-1)'/(L-1)); w=w/sum(w);
z=zeros(numel(starts),1);t=zeros(size(z));
for j=1:numel(starts)
    ix=starts(j):starts(j)+L-1;
    z(j)=sum(double(d.iq(ix)).*conj(double(d.reference(ix))).*w);
    t(j)=d.t0+(starts(j)-1+(L-1)/2)/d.fs;
end
increments=angle(z(2:end).*conj(z(1:end-1)));
errorHz=increments./(2*pi*diff(t));
tm=(t(1:end-1)+t(2:end))/2;
span=max(1,round(cfg.frequencySmooth_us*1e-6/mean(diff(t))));
smoothHz=movmean(errorHz,span);
valid=tm>=(cfg.origin_us+cfg.edgeTrim_us)*1e-6 & ...
    tm<=(cfg.origin_us+cfg.duration_us-cfg.edgeTrim_us)*1e-6;
% 低幅度点不参与相位指标，但记录数量；不把它们默认为通过。
good=abs(z(1:end-1))>median(abs(z))*0.1 & abs(z(2:end))>median(abs(z))*0.1;
missing=nnz(valid & ~good);
assert(missing==0,'LFM:PhaseAmplitude','有效范围存在低幅度点，无法可靠计算相位线性度；请检查波形或缩小范围。');
assert(max(abs(increments(valid)))<pi/2,'LFM:PhaseSampling','相邻残差相位变化过大，请缩短解调步距并核对目标。');
valid=valid & good;
assert(nnz(valid)>10,'有效相位点不足。');
u=(tm(valid)-cfg.origin_us*1e-6); freq=cfg.start_MHz*1e6+slope(cfg)*u+smoothHz(valid);
center=mean(u);fit=[ones(size(u)),(u-center)/max(u-center)]\freq;
fitted=fit(1)+fit(2)*(u-center)/max(u-center);nonlinear=freq-fitted;
B=abs(cfg.stop_MHz-cfg.start_MHz)*1e6;
r=struct('target_error_raw_rms_hz',sqrt(mean(errorHz(valid).^2)), ...
    'target_error_rms_hz',sqrt(mean(smoothHz(valid).^2)), ...
    'target_error_max_hz',max(abs(smoothHz(valid))), ...
    'nonlinearity_rms_hz',sqrt(mean(nonlinear.^2)), ...
    'nonlinearity_max_hz',max(abs(nonlinear)), ...
    'nonlinearity_rms_percent',100*sqrt(mean(nonlinear.^2))/B, ...
    'nonlinearity_max_percent',100*max(abs(nonlinear))/B, ...
    'slope_relative_error_ppm',(fit(2)/max(u-center)/slope(cfg)-1)*1e6, ...
    'rejected_low_amplitude_points',missing,'demod_aperture_s',L/d.fs, ...
    'frequency_smoothing_s',span*mean(diff(t)), 'time_s',tm(valid), ...
    'target_error_hz',smoothHz(valid),'nonlinearity_hz',nonlinear, ...
    'phase_difference_max_rad',max(abs(increments(valid))), ...
    'residual_frequency_nyquist_hz',1/(2*mean(diff(t))));
fprintf('目标频误差 RMS %.3f kHz；去最佳直线后的非线性 RMS %.3f kHz / %.6f %%\n', ...
    r.target_error_rms_hz/1e3,r.nonlinearity_rms_hz/1e3,r.nonlinearity_rms_percent);
end

function r = flatness(d,cfg)
n=numel(d.voltage);X=fft(d.voltage);B=abs(cfg.stop_MHz-cfg.start_MHz)*1e6;
limits=sort([cfg.start_MHz cfg.stop_MHz])*1e6;
limits=limits+[1 -1]*B*cfg.flatnessEdgeFraction;
assert(cfg.flatnessEdgeFraction>=0 && cfg.flatnessEdgeFraction<0.5,'平坦度边带排除比例须为 0..0.5。');
bins=(ceil(limits(1)*n/d.fs):floor(limits(2)*n/d.fs))';
assert(~isempty(bins),'平坦度频带内无样本。');
power=abs(double(X(bins+1))).^2;clear X
width=max(1,round(cfg.flatnessSmooth_MHz*1e6/(d.fs/n)));
power=movmean(power,width);level=10*log10(max(power,realmin));
% 移动平均两端只使用完整窗口，避免缩短窗长造成边界偏差。
edge=ceil(width/2);assert(numel(level)>2*edge,'平坦度平滑范围过宽。');
level=level(edge+1:end-edge);bins=bins(edge+1:end-edge);
r=struct('peak_to_peak_db',max(level)-min(level), ...
    'p95_p5_db',percentile(level,95)-percentile(level,5), ...
    'frequency_hz',bins*d.fs/n,'relative_level_db',level-mean(level), ...
    'included_band_hz',[bins(1) bins(end)]*d.fs/n, ...
    'smoothing_hz',width*d.fs/n,'definition','unwindowed whole-slot RF energy spectrum; frequency power average');
fprintf('带内平坦度：峰谷 %.3f dB；P95-P5 %.3f dB；频率平滑 %.3f MHz\n', ...
    r.peak_to_peak_db,r.p95_p5_db,r.smoothing_hz/1e6);
end

function r = localSfdr(d,cfg)
L=cfg.sfdrWindow;validateattributes(L,{'numeric'},{'scalar','integer','>=',32});
assert(L<=numel(d.voltage),'SFDR 窗口超过脉冲长度。');
assert(cfg.sfdrFrames>=0 && fix(cfg.sfdrFrames)==cfg.sfdrFrames,'SFDR 帧数须为非负整数。');
if cfg.sfdrFrames==0
    starts=unique([1:floor(L/2):numel(d.voltage)-L+1,numel(d.voltage)-L+1]);
else
    starts=unique(round(linspace(1,numel(d.voltage)-L+1,cfg.sfdrFrames)));
end
f=(0:floor(L/2))'*d.fs/L; w=0.5-0.5*cos(2*pi*(0:L-1)'/(L-1));
search=f>=cfg.sfdrBand_MHz(1)*1e6 & f<=cfg.sfdrBand_MHz(2)*1e6;
radius=ceil(cfg.sfdrIntegration_MHz*1e6/(d.fs/L));
halfWidth=radius*d.fs/L;
assert(halfWidth>=abs(slope(cfg))*L/d.fs/2+2*d.fs/L, ...
    'SFDR 积分范围不足以覆盖窗内扫频展宽，请增加 sfdrIntegration_MHz 或缩短窗长。');
assert(cfg.sfdrGuard_MHz*1e6>=halfWidth,'SFDR 保护带必须大于积分半带宽。');
value=zeros(numel(starts),1);t=value;mainFreq=value;spurFreq=value;
for j=1:numel(starts)
    ix=starts(j):starts(j)+L-1;t(j)=d.t0+(starts(j)-1+(L-1)/2)/d.fs;
    x=double(d.voltage(ix));a=abs(fft((x-mean(x)).*w));a=a(1:numel(f));
    expected=cfg.start_MHz*1e6+slope(cfg)*(t(j)-cfg.origin_us*1e-6);
    near=search & abs(f-expected)<=cfg.sfdrTrack_MHz*1e6;
    assert(any(near),'目标不在 SFDR 搜索频带内。');
    ids=find(near);[~,p]=max(a(near));mainFreq(j)=f(ids(p));
    mainIndex=ids(p);power=a.^2;
    mainPower=sum(power(max(1,mainIndex-radius):min(numel(f),mainIndex+radius)));
    bandPower=movsum(power,[radius radius]);
    % 候选杂散的整个积分窗口须处于保护带外、仪器搜索带内。
    outside=search & abs(f-mainFreq(j))>cfg.sfdrGuard_MHz*1e6+halfWidth & ...
        f>=cfg.sfdrBand_MHz(1)*1e6+halfWidth & f<=cfg.sfdrBand_MHz(2)*1e6-halfWidth;
    assert(any(outside),'SFDR 搜索范围没有旁带。');
    ids=find(outside);[spur,p]=max(bandPower(outside));spurFreq(j)=f(ids(p));
    value(j)=10*log10(mainPower/max(spur,realmin));
end
r=struct('worst_db',min(value),'p05_db',percentile(value,5),'median_db',median(value), ...
    'time_s',t,'sfdr_db',value,'main_frequency_hz',mainFreq,'spur_frequency_hz',spurFreq, ...
    'bin_hz',d.fs/L,'hann_enbw_hz',d.fs*sum(w.^2)/sum(w)^2, ...
    'main_guard_hz',cfg.sfdrGuard_MHz*1e6,'search_band_hz',cfg.sfdrBand_MHz*1e6, ...
    'integration_halfwidth_hz',halfWidth,'frame_count',numel(starts), ...
    'time_coverage_fraction',(L+sum(min(diff(starts),L)))/numel(d.voltage), ...
    'definition','local Hann STFT integrated-band power ratio; strongest off-track band incl noise; not CW sfdr()');
fprintf('局部扫频 SFDR：最差 %.3f dB；P05 %.3f dB；中位 %.3f dB；ENBW %.3f MHz\n', ...
    r.worst_db,r.p05_db,r.median_db,r.hann_enbw_hz/1e6);
end

function k = slope(cfg)
k=(cfg.stop_MHz-cfg.start_MHz)*1e6/(cfg.duration_us*1e-6);
end

function [w,F] = taylor30(n)
% Taylor nbar=4，SLL=-30 dB；与 MathWorks taylorwin 的定义一致。
A=acosh(10^(30/20))/pi;nb=4;s2=nb^2/(A^2+(nb-0.5)^2);F=zeros(1,nb-1);
for m=1:nb-1
    others=setdiff(1:nb-1,m);
    F(m)=(-1)^(m+1)*prod(1-m^2./(s2*(A^2+((1:nb-1)-0.5).^2)))/ ...
        (2*prod(1-m^2./others.^2));
end
w=zeros(n,1,'single');
for a=1:1048576:n
    ix=a:min(n,a+1048575);u=(ix(:)-0.5)/n-0.5;part=ones(size(u));
    for m=1:nb-1,part=part+2*F(m)*cos(2*pi*m*u);end
    w(ix)=part;
end
end

function q = firstNull(F)
if isempty(F),q=1;return;end
x=linspace(0,4,40001)';y=sincLocal(x);
for m=1:numel(F),y=y+F(m)*(sincLocal(x-m)+sincLocal(x+m));end
a=abs(y);i=find(a(2:end-1)<a(1:end-2) & a(2:end-1)<=a(3:end),1)+1;
assert(~isempty(i),'无法确定 Taylor 主瓣第一零点。');q=x(i);
end

function y = sincLocal(x)
y=ones(size(x));ix=x~=0;y(ix)=sin(pi*x(ix))./(pi*x(ix));
end

function y = percentile(x,p)
x=sort(x(:));u=1+(numel(x)-1)*p/100;lo=floor(u);hi=ceil(u);
y=x(lo)+(u-lo)*(x(hi)-x(lo));
end
