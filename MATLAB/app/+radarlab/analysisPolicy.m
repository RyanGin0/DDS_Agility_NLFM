function p=analysisPolicy(cfg)
%ANALYSISPOLICY Explicit ceilings for temporary arrays and inspected frames.
% Optional analysis_limits may lower these ceilings for a smaller machine.
% Original capture arrays are never shortened or modified by this policy.
p=struct('version',1,'chunk_samples',262144,'max_fft_samples',1048576, ...
 'max_spectrum_frames',32,'max_stft_frames',800,'max_stft_window_samples',8192, ...
 'max_lfm_frames',4096,'max_boundary_envelope_samples',65536,'max_hop_edges',8192);
if nargin==0 || ~isfield(cfg,'analysis_limits'),return,end
limits=cfg.analysis_limits;
assert(isstruct(limits) && isscalar(limits),'Radar:AnalysisLimits','analysis_limits 须为标量结构');
names=fieldnames(limits);supported=setdiff(fieldnames(p),{'version'});
for k=1:numel(names)
 name=names{k};
 assert(ismember(name,supported),'Radar:AnalysisLimits','未知分析预算字段：%s',name);
 v=limits.(name);
 minimum=1;
 if ismember(name,{'chunk_samples','max_fft_samples','max_stft_window_samples'}),minimum=128;end
 if strcmp(name,'max_boundary_envelope_samples'),minimum=256;end
 if strcmp(name,'max_lfm_frames'),minimum=16;end
 if strcmp(name,'max_hop_edges'),minimum=257;end
 if strcmp(name,'max_stft_frames'),minimum=16;end
 assert(isnumeric(v) && isreal(v) && isscalar(v) && isfinite(v) && v==fix(v) && v>=minimum && v<=p.(name), ...
  'Radar:AnalysisLimits','%s 须为 %d～%d 的整数；只能收紧默认预算',name,minimum,p.(name));
 p.(name)=double(v);
end
% Both algorithms use power-of-two FFT/window lengths.
p.max_stft_window_samples=2^floor(log2(p.max_stft_window_samples));
end
