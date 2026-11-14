function plotSTFT(ax,a)
% Shift display time to zero; preserve measured intervals and input data.
st=a.time_s;if isfield(a,'stft_time_s'),st=a.stft_time_s;end
f=a.stft_frequency_hz;z=double(a.stft_db);
finite=z(isfinite(z));assert(~isempty(finite),'Radar:STFT','时频图没有有效幅度数据');
z=z-max(finite);z(~isfinite(z))=-Inf;
displayTime=(st(:)-min(st(:)))*1e6;
imagesc(ax,displayTime,f(:)/1e9,z);axis(ax,'xy');
xlabel(ax,'相对时间 (μs)');ylabel(ax,'频率 (GHz)');title(ax,'采集数据时频图');
set(ax,'CLim',[-25 0]);cb=colorbar(ax);cb.Label.String='归一化幅度 (dB)';cb.Ticks=-25:5:0;
if numel(st)>1 && max(displayTime)>0,xlim(ax,[0 max(displayTime)]);end
% Display the complete measured spectrum, including diagnostic out-of-band
% content. A chassis-specific range would hide valid direct-DAC recordings.
frequency=f(isfinite(f));
if numel(frequency)>1 && max(frequency)>min(frequency)
 ylim(ax,[min(frequency) max(frequency)]/1e9);
end
end
