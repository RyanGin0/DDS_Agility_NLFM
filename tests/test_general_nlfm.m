function test_general_nlfm(outputDir)
if nargin==0, outputDir=''; end
% Whole-pulse phase checks, including the pressure case and every RF seam.
root=fileparts(fileparts(mfilename('fullpath')));
app=fullfile(root,'MATLAB','app');
addpath(app);
T=10e-6; fs=6.4e9; f0=6.85e9; B=100e6;
cfg=radarlab.defaults;cfg.mode='NLFM';cfg.nlfm_model='general';
cfg.pulse_s=T;cfg.pri_s=500e-6;cfg.compensation_enabled=true;
cfg.quality_file='@models/H_fullband_closedloop_20261110.mat';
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
        cfg.nlfm_input=@(t)f(t)+(c-1)*2.5e9;
        corrected=radarlab.compile(cfg,app);
        assert(corrected.report.r2>=0.999999 && corrected.report.compensation);
        assert(isequal(corrected.report.enabled,[c==1 c==2]));
        if k==1, assert(numel(p.wordLength)==1); end
        fprintf('NLFM channel=%d law=%d segments=%d R2=%.12f H_R2=%.12f\n', ...
            c-1,k,numel(p.wordLength),p.r2,corrected.report.r2);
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
c=radarlab.defaults;
c.mode='NLFM';c.nlfm_model='general';c.pulse_s=T;c.pri_s=500e-6;
c.nlfm_input=target;c.compensation_enabled=true;
c.quality_file='@models/H_fullband_closedloop_20261110.mat';
b=radarlab.compile(c,app);
[loaded,report]=waveform.compile(b.cfg);
assert(isequal(loaded,b.packet) && report.r2>=0.999999);
assert(numel(report.wordStart)==2048 && isempty(report.firstPrefetchFailure));
assert(numel(b.packet)==521488 && numel(report.mask)==64);
assert(isequal(report.segmentCountPerChannel,[2048 2048]) && report.minSegmentWords==19);
assert(report.firstLegacyOverflowWord==2500 && report.minPrefetchSlackWords==41);
assert(isequal(report.prefetchDeadlineWord-report.prefetchReadyWord,report.prefetchSlackWords));
excess=p;
excess.maskWord=uint32((0:256)');
excess.mask=repmat(uint16(255),257,1);
try
    radarlab.packNLFM(excess,200000,0.5,{uint32([]),uint32([])},[0 0]);
    error('Radar:CapacityTest','An oversized schedule was accepted.');
catch exception
    assert(strcmp(exception.identifier,'Radar:NLFMMasks') && contains(exception.message,'word 256'));
end
fprintf('NLFM_CALIBRATED_PASS segments_each=%d events=%d R2=%.12f rmse_Hz=%.3f peak_Hz=%.3f min_slack=%d packet_bytes=%d\n', ...
 numel(report.wordStart),numel(report.mask),report.r2,report.rmseHz,report.peakHz,min(report.prefetchSlackWords),numel(b.packet));
if ~isempty(outputDir)
    file=fopen(fullfile(outputDir,'pressure.bin'),'wb');assert(file>=0);
    cleanup=onCleanup(@() fclose(file));
    assert(fwrite(file,b.packet,'uint8')==numel(b.packet));
    clear cleanup
    short=c;short.pulse_s=1e-6+1/fs;short.pri_s=2e-6;short.compensation_enabled=false;
    short.nlfm_input=@(t)8.99e9+50e6*sin(2*pi*t/short.pulse_s);
    pshort=radarlab.compile(short,app);
    file=fopen(fullfile(outputDir,'short.bin'),'wb');assert(file>=0);
    cleanup=onCleanup(@() fclose(file));
    assert(fwrite(file,pshort.packet,'uint8')==numel(pshort.packet));
end
% Irregular knot spacing gives three nonperiodic handoffs. Verify ownership
% against the input's interpolated reference rather than crossing counts alone.
c.compensation_enabled=false;c.pulse_s=20e-6;c.nlfm_input=[0 8.7e9;3e-6 9.1e9;7e-6 8.8e9;20e-6 9.3e9];
b=radarlab.compile(c,app);
assert(b.report.r2>=0.999999 && numel(b.report.mask)==3);
% A tangency on one DAC sample must still issue a single-lane CH1 mask.
T=1e-6; at=(16*50+5)/fs;
touch=radarlab.fitNLFM(@(t)9e9-100e6*((t-at)/T).^2,T);
assert(isequal(touch.maskWord,uint32(50)) && isequal(touch.mask,uint16(32)));
end
