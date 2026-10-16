function result = analyze_saved_scope(dataFile, options)
%ANALYZE_SAVED_SCOPE 离线分析控制面板保存的 scope_*.mat，无设备操作。
% 用法：
%   r = analyze_saved_scope('D:\vivado_workspace\DDS_Agility_NLFM\project\reports\scope_....mat');
%   r = analyze_saved_scope(file, Channels=1, TimeRange_s=[0 500e-6], ...
%       FrequencyBand_hz=[10e6 200e6], WindowSamples=8192);
% 不传文件时读取工作区根目录内最近修改的 scope_*.mat。
% 结果保存在返回结构体；本函数不自动写文件、不覆盖采集文件。
% FFT 使用所选时间范围的前 MaxFFTSamples 点；STFT 的每帧使用连续原始点，
% 帧数受 MaxFrames 限制，不降采样信号。所有时间保留仪器坐标。
% 峰值轨迹是所选频带内最强谱峰，不自动认定为目标波形或射频频率。
% 文件含多通道并不证明跨通道同步，本函数不推断相位/延迟或给出 RF PASS。
arguments
    dataFile (1,1) string = ""
    options.Channels (1,:) double {mustBeInteger,mustBePositive} = []
    options.TimeRange_s (1,2) double = [-Inf Inf]
    options.FrequencyBand_hz (1,2) double = [0 Inf]
    options.WindowSamples (1,1) double {mustBeInteger,mustBePositive} = 4096
    options.MaxFrames (1,1) double {mustBeInteger,mustBePositive} = 400
    options.MaxFFTSamples (1,1) double {mustBeInteger,mustBePositive} = 1048576
    options.Plot (1,1) logical = true
end
assert(all(~isnan(options.TimeRange_s)) && options.TimeRange_s(2)>options.TimeRange_s(1), ...
    'DDSAnalysis:TimeRange','时间范围必须递增。');
assert(all(~isnan(options.FrequencyBand_hz)) && options.FrequencyBand_hz(1)>=0 && ...
    options.FrequencyBand_hz(2)>options.FrequencyBand_hz(1), ...
    'DDSAnalysis:FrequencyBand','频带必须非负且递增。');
assert(options.WindowSamples>=8 && options.MaxFFTSamples>=8, ...
    'DDSAnalysis:Window','FFT 和 STFT 至少需要 8 点。');
if strlength(dataFile)==0
    folder=fileparts(fileparts(mfilename('fullpath')));
    files=dir(fullfile(folder,'scope_*.mat'));
    assert(~isempty(files),'DDSAnalysis:NoFile','默认目录没有 scope_*.mat：%s',folder);
    [~,i]=max([files.datenum]);dataFile=string(fullfile(files(i).folder,files(i).name));
end
assert(isfile(dataFile),'DDSAnalysis:NoFile','找不到文件：%s',dataFile);
vars=whos('-file',dataFile);
assert(any(strcmp({vars.name},'capture')),'DDSAnalysis:Format', ...
    '需要将当前波形保存为 MAT 得到的 capture 数据；配置 MAT 不含波形。');
loaded=load(dataFile,'capture');capture=loaded.capture;clear loaded
assert(isstruct(capture) && isfield(capture,'channels') && iscell(capture.channels), ...
    'DDSAnalysis:Format','capture.channels 格式不符。');
available=cellfun(@(c)c.channel,capture.channels);
selected=options.Channels;if isempty(selected),selected=available;end
assert(all(ismember(selected,available)),'DDSAnalysis:Channel','指定通道未保存到该文件。');
result=struct('source_file',dataFile,'hardware_or_rf_acceptance',false, ...
    'channels',{{}},'summary',table);
for key={'capture_id','evidence_kind','identity','utc','settings','cross_channel_record_synchronization_verified'}
    if isfield(capture,key{1}),result.(key{1})=capture.(key{1});end
end
fprintf('读取：%s\n',dataFile);
for k=1:numel(selected)
    c=capture.channels{find(available==selected(k),1)};
    t=double(c.time_s(:));v=double(c.voltage_v(:));
    assert(numel(t)==numel(v) && numel(t)>=8 && all(isfinite(t)) && all(isfinite(v)), ...
        'DDSAnalysis:Data','时间、电压必须有限且长度相同。');
    % 只检查原始轴，不移动触发零点，不重新采样。
    delta=diff(t);dt=median(delta);
    assert(dt>0 && all(abs(delta-dt)<=max(1e-15,dt*1e-6)), ...
        'DDSAnalysis:Sampling','时间轴非均匀或包含缺失点，不能直接执行 FFT/STFT。');
    clear delta
    ix=find(t>=options.TimeRange_s(1) & t<=options.TimeRange_s(2));
    assert(numel(ix)>=8,'DDSAnalysis:ROI','所选时间范围不足 8 个样本。');
    t=t(ix);v=v(ix);clear ix
    fs=1/dt;n=numel(v);dc=mean(v);rmsV=sqrt(mean(v.^2));acRms=sqrt(mean((v-dc).^2));
    nfft=min(n,options.MaxFFTSamples);w=hannLocal(nfft);
    spectrum=fft((v(1:nfft)-mean(v(1:nfft))).*w);
    amplitude=abs(spectrum(1:floor(nfft/2)+1))/sum(w);
    amplitude(2:end)=2*amplitude(2:end);
    if mod(nfft,2)==0,amplitude(end)=amplitude(end)/2;end
    frequency=(0:floor(nfft/2))'*fs/nfft;
    band=frequency>=options.FrequencyBand_hz(1) & frequency<=options.FrequencyBand_hz(2);
    assert(any(band),'DDSAnalysis:Band','频带不包含任何 FFT 频点；上限必须位于采样 Nyquist 范围内。');
    bins=find(band);[peakV,peakBin]=max(amplitude(band));peakHz=frequency(bins(peakBin));
    L=min(n,options.WindowSamples);win=hannLocal(L);hop=max(1,floor(L/2));
    starts=1:hop:n-L+1;
    if numel(starts)>options.MaxFrames
        starts=unique(round(linspace(1,n-L+1,options.MaxFrames)));
    end
    f=(0:floor(L/2))'*fs/L;
    keep=f>=options.FrequencyBand_hz(1) & f<=options.FrequencyBand_hz(2);
    assert(any(keep),'DDSAnalysis:Band','STFT 频带内无频点，请增加 WindowSamples 或扩大频带。');
    kept=find(keep);a=zeros(nnz(keep),numel(starts));frameTime=zeros(1,numel(starts));
    for j=1:numel(starts)
        pos=starts(j):starts(j)+L-1;segment=v(pos);z=fft((segment-mean(segment)).*win);
        one=abs(z(1:floor(L/2)+1))/sum(win);one(2:end)=2*one(2:end);
        if mod(L,2)==0,one(end)=one(end)/2;end
        a(:,j)=one(keep);frameTime(j)=(t(pos(1))+t(pos(end)))/2;
    end
    [ridgeV,ridgeIndex]=max(a,[],1);ridgeHz=f(kept(ridgeIndex));
    displayIx=unique(round(linspace(1,n,min(n,100000))));
    row=struct('channel',selected(k),'sample_count',n,'sample_rate_hz',fs, ...
        'start_s',t(1),'stop_s',t(end),'dc_v',dc,'rms_v',rmsV,'ac_rms_v',acRms, ...
        'peak_to_peak_v',max(v)-min(v),'spectrum_peak_hz',peakHz, ...
        'spectrum_peak_v',peakV,'fft_samples',nfft,'fft_start_s',t(1), ...
        'fft_stop_s',t(nfft),'fft_resolution_hz',fs/nfft,'stft_resolution_hz',fs/L);
    result.summary=[result.summary;struct2table(row)];
    trace=struct('channel',selected(k),'display_time_s',t(displayIx), ...
        'display_voltage_v',v(displayIx),'frequency_hz',frequency, ...
        'amplitude_peak_v',amplitude,'stft_time_s',frameTime,'stft_frequency_hz',f(keep), ...
        'stft_amplitude_peak_v',a,'ridge_frequency_hz',ridgeHz,'ridge_amplitude_v',ridgeV);
    result.channels{k}=trace;
    if options.Plot
        figure('Name',sprintf('离线采集分析 CH%d',selected(k)));
        tiledlayout(2,2);
        nexttile;plot(trace.display_time_s*1e6,trace.display_voltage_v);grid on;
        xlabel('仪器时间 (us)');ylabel('V');title('时域（显示抽点，指标使用 ROI 全部点）');
        nexttile;plot(frequency(band)/1e6,20*log10(max(amplitude(band),realmin)));grid on;
        xlabel('采样域频率 (MHz)');ylabel('dBV peak');title(sprintf('频谱：ROI 前 %d 点',nfft));
        nexttile;
        if numel(frameTime)>1
            imagesc(frameTime*1e6,f(keep)/1e6,20*log10(max(a,realmin)));axis xy;colorbar;
            xlabel('仪器时间 (us)');ylabel('采样域频率 (MHz)');title('STFT (dBV peak)');
        else
            plot(f(keep)/1e6,20*log10(max(a,realmin)));grid on;
            xlabel('采样域频率 (MHz)');ylabel('dBV peak');title('STFT 单帧频谱');
        end
        nexttile;plot(frameTime*1e6,ridgeHz/1e6,'.-');grid on;
        xlabel('仪器时间 (us)');ylabel('最强谱峰 (MHz)');title('频带内峰值轨迹（未做目标识别）');
    end
end
disp(result.summary);
end

function w=hannLocal(n)
% 周期 Hann 窗，无 Signal Processing Toolbox 依赖。
w=0.5-0.5*cos(2*pi*(0:n-1)'/n);
end
