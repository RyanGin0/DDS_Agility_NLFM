function a=alignNLFM(t,f,good,cfg)
% Infer one scalar time translation from measured STFT ridges. No time warp.
t=t(:);f=f(:);good=good(:);T=cfg.pulse_s;
if isfield(cfg,'reference_time_s') && isfield(cfg,'reference_frequency_hz')
 rt=cfg.reference_time_s(:);rf=cfg.reference_frequency_hz(:);
elseif strcmpi(cfg.nlfm_model,'quadratic')
 rt=linspace(0,T,4097)';rf=cfg.f0_hz+(cfg.f1_hz-cfg.f0_hz)*(rt/T).^2;
else,error('Radar:Alignment','自动对齐失败：缺少本次NLFM参考曲线');end
B=max(rf)-min(rf);assert(B>0 && all(isfinite(rf)),'Radar:Alignment','NLFM参考频率无效');
direction=sign(rf(end)-rf(1));assert(direction~=0 && all(direction*diff(rf)>=0),'Radar:Alignment','自动对齐目前要求单调NLFM参考曲线');
[uf,ix]=unique(rf);ut=rt(ix);idx=find(good & f>=min(rf) & f<=max(rf));
assert(numel(idx)>=8,'Radar:Alignment','自动对齐失败：参考频带内有效实测轨迹不足');
dt=median(diff(t));split=[1;find(diff(t(idx))>3*dt | direction*diff(f(idx))<-.15*B)+1;numel(idx)+1];
best=[];span=-Inf;
for k=1:numel(split)-1
 j=idx(split(k):split(k+1)-1);duration=t(j(end))-t(j(1));
 if numel(j)>=8 && duration>span,best=j;span=duration;end
end
assert(~isempty(best) && span>=.1*T && (max(f(best))-min(f(best)))>=.1*B,'Radar:Alignment','自动对齐失败：可识别的扫频片段太短或没有明显扫频');
offsets=t(best)-interp1(uf,ut,f(best),'linear');origin=median(offsets);
% Robust location estimate supplies a narrow bracket; fit translation only.
objective=@(o)cost(o,t(best),f(best),rt,rf,B);
options=optimset('TolX',max(T*1e-8,eps),'Display','off');
origin=fminbnd(objective,origin-.1*T,origin+.1*T,options);
residual=sqrt(objective(origin));
assert(isfinite(residual) && residual<.15,'Radar:Alignment','自动对齐失败：实测轨迹与当前NLFM参考明显不符，请核对波形类型及参数');
a=struct('origin_s',origin,'selected',false(size(t)),'normalized_alignment_rms',residual, ...
 'method','STFT ridge inverse-reference initialization and time-translation-only fit', ...
 'observed_time_range_s',[t(best(1)) t(best(end))],'reference_duration_s',T);
a.selected(best)=true;
end
function v=cost(o,t,f,rt,rf,B)
pred=interp1(rt,rf,t-o,'linear','extrap');e=((f-pred)/B).^2;
if any(~isfinite(e)),v=1;else,v=mean(e);end
end
