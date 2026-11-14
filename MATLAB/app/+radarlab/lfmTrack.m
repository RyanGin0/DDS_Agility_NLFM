function result=lfmTrack(y,first,last,fs,policy)
%LFMTRACK One bounded pass of the original LSY v2 spectral-peak method.
% This keeps the Kaiser window, no overlap, dB interpolation and 5% edge trim.
% Fit and ideal residuals reuse this trajectory instead of two spectrograms.
count=last-first+1;
assert(count>=256,'Radar:LSYSamples','当前分段数据不足');
N=min(policy.max_stft_window_samples,2^floor(log2(count/16)));N=max(64,N);
nfft=4*N;window=kaiser(N,6);frameCount=floor(count/N);
trim=floor(frameCount*.05);retained=frameCount-2*trim;
frames=unique(round(linspace(trim+1,frameCount-trim,min(retained,policy.max_lfm_frames))));
% Chunk means prevent a second full-length signal allocation.
dc=0;seen=0;
for a=first:policy.chunk_samples:last
 b=min(last,a+policy.chunk_samples-1);q=double(y(a:b));
 assert(all(isfinite(q)),'Radar:LSYSamples','分段中存在非有限样本');
 weight=numel(q);next=seen+weight;dc=dc+(mean(q)-dc)*(weight/next);seen=next;
end
track=zeros(numel(frames),1);df=fs/nfft;nf=nfft/2+1;
for j=1:numel(frames)
 a=first+(frames(j)-1)*N;q=double(y(a:a+N-1));q=q(:)-dc;
 spectrum=fft(q.*window,nfft);mag=abs(spectrum(1:nf));[peak,index]=max(mag);delta=0;
 if index>1 && index<nf
  left=20*log10(mag(index-1));right=20*log10(mag(index+1));center=20*log10(peak);
  denominator=left-2*center+right;
  if denominator<0,delta=max(-.5,min(.5,.5*(left-right)/denominator));end
 end
 track(j)=(index-1+delta)*df;
 if mod(j,64)==0,drawnow limitrate;end
end
result=struct('frequency_hz',track,'time_s',((frames(:)-1)*N+N/2)/fs, ...
 'removed_dc_v',dc,'window_samples',N,'nfft',nfft, ...
 'resource_usage',struct('input_samples',count,'available_frames',frameCount, ...
 'edge_trimmed_frames',retained,'processed_frames',numel(frames), ...
 'frame_subsampled',retained>policy.max_lfm_frames,'frame_indices',frames, ...
 'maximum_fft_samples',nfft,'spectrogram_matrix_allocated',false, ...
 'dc_chunk_samples',policy.chunk_samples));
end
