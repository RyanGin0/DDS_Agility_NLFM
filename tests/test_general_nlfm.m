function test_general_nlfm
% Whole-pulse phase checks, including the pressure case and every RF seam.
root=fileparts(fileparts(mfilename('fullpath')));
addpath(fullfile(root,'MATLAB','app'));
T=10e-6; fs=6.4e9; f0=6.85e9; B=100e6;
laws={@(t) f0+B*(t/T).^2, ...
    @(t) f0+B*(t/T).^3.*(10+(t/T).*(-15+6*t/T)), ...
    @(t) f0+B*(1+sin(2*pi*t/T))/2, ...
    @(t) f0+B*expm1(3*t/T)/expm1(3)};
for c=1:2
    for k=1:numel(laws)
        f=laws{k};
        p=radarlab.fitNLFM(@(t) f(t)+(c-1)*2.5e9,T);
        assert(p.r2>=0.999999 && isequal(p.enabled,[c==1 c==2]));
        assert(isempty(p.firstPrefetchFailure));
        if k==1, assert(numel(p.wordLength)==1); end
        fprintf('NLFM channel=%d law=%d segments=%d R2=%.12f\n',c-1,k,numel(p.wordLength),p.r2);
    end
end
T=100e-6; w=2*pi*32/T;
target=@(t) 9e9-2.5e9*cos(w*t);
ref=@(a,b) 9e9-2.5e9*cos(w*(a+b)/2)*sin(w/(2*fs))/(w/(2*fs));
p=radarlab.fitNLFM(target,T,'IntervalMeanHz',ref);
assert(p.r2>=0.999999 && all(p.enabled) && p.sampleCount==640000);
assert(numel(p.mask)==64 && any(p.mask~=0 & p.mask~=65535));
assert(p.legacySegmentOverflow>0 && isempty(p.firstPrefetchFailure));
owner=zeros(16,p.wordCount,'logical'); select=false; event=1;
for k=1:p.wordCount
    if event<=numel(p.maskWord) && double(p.maskWord(event))==k-1
        owner(:,k)=bitget(p.mask(event),1:16)~=0;
        select=owner(end,k);event=event+1;
    else
        owner(:,k)=select;
    end
end
assert(isequal(owner(:),p.referenceHz(1:end-1)>=9e9));
f=ref(p.referenceTimeS(1:end-2),p.referenceTimeS(2:end-1));
r2=1-sum((f-p.actualMeanHz).^2)/sum((p.actualMeanHz-mean(p.actualMeanHz)).^2);
assert(abs(r2-p.r2)<1e-12);
fprintf('NLFM_PRESSURE_PASS segments_each=%d events=%d R2=%.12f rmse_Hz=%.3f peak_Hz=%.3f min_slack=%d first_legacy_overflow_word=%d\n', ...
    numel(p.wordLength),numel(p.mask),p.r2,p.rmseHz,p.peakHz,min(p.prefetchSlackWords),p.wordStart(129));
end
