function r = capture_frequency_track(file, channel, pulseStartUs, widthUs)
% 三个入口共用的数据读取和 STFT；不访问仪器，不修改采集文件。
% 算法对应指定工具包 lfmLinearitySTFT：Kaiser窗、谱峰、dB抛物线插值。
% 逐窗计算，最多1000个时间位置，避免1ms记录创建数GB的STFT矩阵。
toolkit=fullfile(fileparts(mfilename('fullpath')),'analysis_toolkit');
assert(isfile(fullfile(toolkit,'lfmSpectrogram.m')),'找不到指定的 LFM 工具包');
addpath(toolkit);
validateattributes(widthUs,{'numeric'},{'scalar','real','finite','positive'});
validateattributes(pulseStartUs,{'numeric'},{'scalar','real','finite'});
S=load(file,'capture');assert(isfield(S,'capture'),'请选择 capture_scope 保存的 MAT 文件');
cap=S.capture;ids=cellfun(@(c)c.channel,cap.channels);idx=find(ids==channel,1);
assert(~isempty(idx),'文件中没有所选通道');c=cap.channels{idx};clear S cap
fs=1/c.axis_interval_s;t0=c.time_s(1);count=numel(c.voltage_v);
recordEnd=t0+count/fs;wantedStart=pulseStartUs*1e-6;wantedEnd=(pulseStartUs+widthUs)*1e-6;
first=max(1,ceil((wantedStart-t0)*fs-1e-6)+1);
last=min(count,ceil((wantedEnd-t0)*fs-1e-6));
coverage=max(0,min(recordEnd,wantedEnd)-max(t0,wantedStart))/(widthUs*1e-6);
complete=t0<=wantedStart+.01/fs && recordEnd>=wantedEnd-.01/fs;
label=sprintf('局部记录：覆盖 %.2f%%，不能代表整段波形',100*coverage);
if complete,label='完整时间窗口（不代表信号质量通过）';end
r=struct('file',char(file),'channel',channel,'pulse_start_us',pulseStartUs,'width_us',widthUs, ...
    'valid',false,'complete',complete,'coverage_fraction',coverage,'status',label, ...
    'record_range_us',[t0 recordEnd]*1e6,'requested_range_us',[pulseStartUs pulseStartUs+widthUs], ...
    'fs',fs,'reason','');
fprintf('采集范围 [%.6f, %.6f) us；目标 [%.6f, %.6f) us。%s\n',r.record_range_us,r.requested_range_us,label);
if ~complete
    fprintf('提示：仅分析交集，不平移时间、不缩短理想扫频时长。完整评估请扩大示波器记录范围。\n');
end
if last-first+1<128
    r.reason='目标窗口与记录无重叠，或重叠不足128点。请根据下图填写脉冲起点，或重新采集。';
    fprintf('%s\n',r.reason);
    figure('Name','无法分析：采集窗口检查');keep=unique(round(linspace(1,count,min(count,10000))));
    plot(c.time_s(keep)*1e6,c.voltage_v(keep));xlabel('示波器时间 / us');ylabel('V');title(r.reason);grid on;
    return
end
y=double(c.voltage_v(first:last));y=y(:);
if any(~isfinite(y)) || max(abs(y))==0
    r.reason='选定窗口为全零或存在无效数值，无法提取频率轨迹。';
    fprintf('%s\n',r.reason);return
end
origin=c.time_s(first)-pulseStartUs*1e-6;clear c
windowLength=min(8192,2^floor(log2(numel(y)/2)));
assert(windowLength>=64,'分析至少需要64个采样点');
nfft=4*windowLength;window=kaiser(windowLength,6);
starts=unique(round(linspace(1,numel(y)-windowLength+1,min(1000,numel(y)-windowLength+1))));
assert(numel(starts)>=3,'脉冲太短，无法形成频率轨迹');
plotBins=1:nfft/2+1; % 保留所有频率栅格，避免绘图抽点漏掉窄谱峰
power=zeros(numel(plotBins),numel(starts),'single');track=zeros(numel(starts),1);time=track;
for k=1:numel(starts)
    part=y(starts(k):starts(k)+windowLength-1);
    [s,f,tt]=lfmSpectrogram(part,fs,'Window',window,'NFFT',nfft,'Noverlap',0,'IsPlot',false);
    mag=abs(s(:,1));[peak,j]=max(mag);delta=0;
    if j>1 && j<numel(f)
        db=20*log10(max(mag(j-1:j+1),realmin));den=db(1)-2*db(2)+db(3);
        if den<0,delta=max(-.5,min(.5,.5*(db(1)-db(3))/den));end
    end
    track(k)=f(j)+delta*(f(2)-f(1));time(k)=origin+(starts(k)-1)/fs+tt(1);
    power(:,k)=single(mag(plotBins));
end
r.valid=true;r.time_s=time;r.frequency_hz=track;r.window_samples=windowLength;r.nfft=nfft;
r.fft_bin_hz=fs/nfft;r.window_duration_s=windowLength/fs;r.spectrum_frequency_hz=f(plotBins);
r.spectrum_db=20*log10(max(power,realmin('single'))/max(power(:)));
r.method='Toolkit STFT peak + dB parabolic interpolation; no alignment or seam exclusion';
fprintf('STFT：窗长 %d 点（%.3f ns），NFFT=%d，栅格 %.3f MHz；栅格不等于测量精度。\n',windowLength,windowLength/fs*1e9,nfft,fs/nfft/1e6);
end
