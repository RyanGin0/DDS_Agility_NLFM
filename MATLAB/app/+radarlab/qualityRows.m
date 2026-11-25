function rows=qualityRows(a)
mode=upper(string(a.config.mode));m=a.metrics;
if isfield(a,'status') && strcmp(a.status,'算法未能可靠提取'),m=struct();end
if mode=="LFM"
 key='linearity_max_over_bandwidth';label='LFM线性度（无量纲）';
 if isfield(m,'worst_linearity_max_over_bandwidth'),key='worst_linearity_max_over_bandwidth';label='LFM线性度（最差分段，无量纲）';end
 if isfield(m,key),rows={label,radarlab.formatMetric(m.(key))};else
  reason='未能可靠计算';if isfield(a,'parameters') && isfield(a.parameters,'reference_mismatch') && a.parameters.reference_mismatch,reason='当前实测记录与配置不一致，请重新采集';end
  rows={label,reason};
 end
elseif mode=="NLFM"
 if isfield(m,'ideal_R2')
  v=m.ideal_R2;text=sprintf('%.17g',v);
  if isfinite(v) && v~=0 && contains(lower(text),'e'),text=sprintf('%.*f',max(0,16-floor(log10(abs(v)))),v);end
  rows={'NLFM相似度 R²',text};
 else
  reason='未能可靠计算';if isfield(a,'warnings') && ~isempty(a.warnings),reason=a.warnings{end};end
  rows={'NLFM相似度 R²',reason};
 end
else
 names=fieldnames(m);rows=cell(numel(names),2);
 for k=1:numel(names),key=names{k};v=m.(key);label=key;if endsWith(key,'_hz') && isnumeric(v),v=v/1e9;label=[extractBefore(key,strlength(key)-2) '_GHz'];end;rows(k,:)={label,radarlab.formatMetric(v)};end
 return
end
pulse=struct();if isfield(a,'measured_pulse'),pulse=a.measured_pulse;end
labels={'实际起始频率（GHz）';'实际终止频率（GHz）';'实际脉宽（µs）'};
keys={'start_frequency_hz','end_frequency_hz','width_s'}; scales=[1e-9 1e-9 1e6];
values=repmat({'未测得'},3,1);
for k=1:3
 if isfield(pulse,keys{k}) && isscalar(pulse.(keys{k})) && isfinite(pulse.(keys{k}))
  values{k}=sprintf('%.7g',pulse.(keys{k})*scales(k));
 end
end
rows=[labels values;rows];
end
