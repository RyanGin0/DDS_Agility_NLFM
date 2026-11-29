function plan = fitNLFM(frequencyHz, durationS, options)
%FITNLFM Compile an RF frequency function to the FPGA's cubic phase segments.
arguments
    frequencyHz (1,1) function_handle
    durationS (1,1) double {mustBeFinite,mustBePositive}
    options.InitialPhaseTurns (1,1) double {mustBeFinite} = 0
    options.IntervalMeanHz = []
    options.InversePhaseTurns = []
    options.R2 (1,1) double {mustBeGreaterThan(options.R2,0),mustBeLessThanOrEqual(options.R2,1)} = 0.999999
    options.SegmentCapacity (1,1) double {mustBeInteger,mustBePositive} = 2048
end
fs = 6.4e9;
samples = round(fs*durationS);
if samples<1024 || samples>3200000 || abs(fs*durationS-samples)>1e-6
    error('Radar:NLFMDuration','Use the DAC sample grid and a 0.16–500 us pulse.');
end
words=ceil(samples/16);
padded=16*words;
t=(0:samples)'/fs;
edges=readFrequency(frequencyHz,t);
if isempty(options.IntervalMeanHz)
    half=readFrequency(frequencyHz,(t(1:end-1)+t(2:end))/2);
    left=readFrequency(frequencyHz,(3*t(1:end-1)+t(2:end))/4);
    right=readFrequency(frequencyHz,(t(1:end-1)+3*t(2:end))/4);
    coarse=(edges(1:end-1)+4*half+edges(2:end))/6;
    fine=(edges(1:end-1)+4*left+2*half+4*right+edges(2:end))/12;
    ref=fine+(fine-coarse)/15;
else
    means=options.IntervalMeanHz(t(1:end-1),t(2:end));
    ref=readFrequency(@(~) means,t(1:end-1));
end
% 9 GHz is the shared RF origin for fitting. Fit channel phase relative to
% its own LO, including while muted, so re-entry uses the global RF time.
rfSplit=9e9; lo=[6.05e9 8.55e9];
owner=1+(edges(1:samples)>=rfSplit);
crossings=find(diff(owner)~=0);
enabled=arrayfun(@(c)any(owner==c),1:2);
if all(ref==ref(1))
    error('Radar:NLFMConstant','Use CW for a constant frequency trajectory.');
end
correction=zeros(padded+1,2);
if ~isempty(options.InversePhaseTurns)
    for c=find(enabled)
        v=options.InversePhaseTurns(c,edges);
        validateattributes(v,{'double'},{'real','finite','size',[samples+1 1]});
        correction(:,c)=[v;repmat(v(end),padded-samples,1)];
    end
end
edges=[edges; repmat(edges(end),padded-samples,1)];
extendedRef=[ref;repmat(edges(end),padded-samples,1)];
phaseMask=bitshift(uint64(1),60)-1;
rfUndo=t(1:samples)*lo-correction(1:samples,:);
rfUndo=rfUndo-floor(rfUndo);
segmentCount=1;
while true
    split=round(linspace(0,words,segmentCount+1));
    phase=zeros(padded,2,'uint32'); coeff=zeros(segmentCount,4,2,'int64');
    for c=find(enabled)
        atStart=options.InitialPhaseTurns+correction(1,c);
        p=bitand(uint64(round(mod(atStart,1)*2^60)),phaseMask);
        correctionHz=diff(correction(:,c))*fs;
        for j=1:segmentCount
            a=16*split(j); b=16*split(j+1); L=b-a;
            intervalHz=extendedRef(a+1:b)+correctionHz(a+1:b)-lo(c);
            % Centered, orthogonal frequency basis with the exact mean.
            % Integrating the fitted quadratic gives a cubic phase whose
            % segment integral matches the reference, including inverse H.
            x=((0:L-1)'-(L-1)/2)/(L/2);
            m2=mean(x.^2); x2=x.^2-m2;
            avg=mean(intervalHz);
            norm2=[sum(x.^2);sum(x2.^2)];
            basis=[sum(x.*(intervalHz-avg));sum(x2.*(intervalHz-avg))]./norm2;
            cut=crossings(crossings>a & crossings<b);
            if numel(cut)==1
                % Anchor both channels to the same RF phase at the switch.
                % The integral at the end of the segment stays unchanged.
                k=cut-a;
                u=[sum(x(1:k)) sum(x2(1:k))];
                v=u.'./norm2;
                basis=basis+v*((sum(intervalHz(1:k)-avg)-u*basis)/(u*v));
            end
            a1=2/L; x0=x(1);
            differences=int64(round((2^60/fs)*[avg+basis(1)*x0+basis(2)*(x0^2-m2), ...
                a1*(basis(1)+basis(2)*(2*x0+a1)),2*basis(2)*a1^2]));
            coeff(j,:,c)=[int64(p) differences];
            [phase(a+1:b,c),p]=replay(p,differences,L,phaseMask);
        end
    end
    pick=sub2ind([padded 2],(1:samples)',owner);
    rfPhase=double(phase(pick))/2^32+rfUndo(sub2ind([samples 2],(1:samples)',owner));
    raw=diff(rfPhase)*fs;
    reference=ref(1:end-1);
    actual=raw+fs*round((reference-raw)/fs);
    e=actual-reference;
    sst=sum((actual-mean(actual)).^2);
    score=1-sum(e.^2)/sst;
    [peak,worst]=max(abs(e));
    if score>=options.R2, break; end
    if segmentCount==min(options.SegmentCapacity,words)
        error('Radar:NLFMSegments', ...
            'R2 %.12g is below %.12g at the %d-segment limit. Peak error %.9g Hz at sample %d (%.6f us).', ...
            score,options.R2,segmentCount,peak,worst-1,(worst-1)/fs*1e6);
    end
    segmentCount=min([2*segmentCount, options.SegmentCapacity, words]);
end
% A change word has an explicit lane mask. Following words repeat its MSB.
select=reshape([owner==2;repmat(owner(end)==2,padded-samples,1)],16,[]);
masks=uint16(double(2.^(0:15))*double(select)).';
previous=[false;select(end,1:end-1).'];
updated=find((masks~=uint16(previous)*65535));
start=split(1:end-1).';
ready=zeros(size(start)); slack=zeros(size(start));
for j=4:segmentCount
    first=max(ready(j-1)+1,start(j-3));
    if j==4, first=0; end
    ready(j)=first+17;
    slack(j)=start(j)-ready(j);
end
unsafe=find(slack(4:end)<=0,1)+3;
legacyOverflowWord=[];
if segmentCount>128, legacyOverflowWord=start(129); end
plan=struct('sampleCount',samples,'wordCount',words,'tailSamples',mod(samples-1,16)+1, ...
    'enabled',enabled,'wordStart',start,'wordLength',diff(split).','phaseQ60',coeff, ...
    'phase32',phase,'maskWord',uint32(updated-1),'mask',masks(updated), ...
    'referenceTimeS',t,'referenceHz',edges(1:samples+1),'actualMeanHz',actual, ...
    'r2',score,'rmseHz',sqrt(mean(e.^2)),'peakHz',peak,'worstSample',worst-1, ...
    'segmentCountPerChannel',segmentCount*enabled,'minSegmentWords',min(diff(split)), ...
    'prefetchReadyWord',ready(4:end),'prefetchDeadlineWord',start(4:end), ...
    'prefetchSlackWords',slack(4:end),'minPrefetchSlackWords',min(slack(4:end)), ...
    'firstPrefetchFailure',unsafe,'legacySegmentOverflow',max(0,segmentCount-128), ...
    'firstLegacyOverflowWord',legacyOverflowWord);
end

function out=readFrequency(f,t)
out=f(t);
if isscalar(out), out=repmat(out,size(t)); end
validateattributes(out,{'numeric'},{'vector','real','finite','numel',numel(t),'>=',6.5e9,'<=',11.5e9});
out=double(out(:));
end

function [out,p]=replay(p,delta,count,mask)
delta=bitand(typecast(delta,'uint64'),mask);
v=delta(1); a=delta(2); j=delta(3);
half=bitshift(uint64(1),27);
out=zeros(count,1,'uint32');
for k=1:count
    out(k)=uint32(bitshift(bitand(p+half,mask),-28));
    p=bitand(p+v,mask);
    v=bitand(v+a,mask);
    a=bitand(a+j,mask);
end
end
