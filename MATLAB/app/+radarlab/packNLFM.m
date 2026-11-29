function packet = packNLFM(plan,priWords,amplitude,gain,hold)
%PACKNLFM Encode schema3 general NLFM. Preserve the signed Q60 bit patterns.
words=plan.wordCount;
counts=repmat(numel(plan.wordLength),1,2);
counts(~plan.enabled)=1;
if ~isempty(plan.firstPrefetchFailure)
    k=plan.firstPrefetchFailure;
    first=plan.wordStart(k);
    error('Radar:NLFMPrefetch','Segment %d (words [%d,%d)) needs %d more prefetch cycles.', ...
        k,first,first+plan.wordLength(k),1-plan.prefetchSlackWords(k-3));
end
if all(plan.enabled)
    selectionCapacity=256;
    if numel(plan.mask)>selectionCapacity
        first=double(plan.maskWord(selectionCapacity+1));
        error('Radar:NLFMMasks','Selection needs %d entries, capacity %d. First excess at word %d (%.6f us).', ...
            numel(plan.mask),selectionCapacity,first,first/400e6*1e6);
    end
    schedule=encodeLE(reshape([plan.maskWord(:) uint32(plan.mask(:))].',[],1),'uint32');
else
    schedule=uint8([]);
end
slot=record(encodeLE([0 priWords plan.enabled(1) 2 0 plan.enabled(2) 3 0 1 ...
    double(intmax('uint32')) 5 0 0 plan.tailSamples plan.tailSamples],'uint32'));
profiles=zeros(208,1,'uint8'); segments=zeros(88*sum(counts),1,'uint8');
lut=zeros(4*sum(cellfun(@numel,gain)),1,'uint8');
offset=0; lutOffset=0;
for c=1:2
    l=numel(gain{c});
    first=plan.phaseQ60(1,:,c);
    profiles(104*(c-1)+(1:104))=record([encodeLE([c+1 c-1 2 words 0 0],'uint32'); ...
        encodeLE([first int64(0)],'int64');encodeLE([0 0 lutOffset l hold(c) offset counts(c) 65535 0],'uint32')]);
    if l
        lut(lutOffset+(1:4*l))=encodeLE(gain{c},'uint32');
        lutOffset=lutOffset+4*l;
    end
    for k=1:counts(c)
        start=0; length=words;
        if plan.enabled(c),start=plan.wordStart(k);length=plan.wordLength(k);end
        amp=int64(round(amplitude*2^60));
        values=[plan.phaseQ60(k,:,c) amp int64([0 0 0])];
        segments(88*offset+(1:88))=record([encodeLE([k-1 start length],'uint32');encodeLE(values,'int64');zeros(8,1,'uint8')]);
        offset=offset+1;
    end
end
tables=[profiles;slot;segments];
payload=[tables;lut;schedule];
payloadCapacity=586368;
assert(numel(payload)<=payloadCapacity,'Radar:NLFMPayload', ...
    'NLFM payload needs %d bytes, capacity %d (short by %d bytes).', ...
    numel(payload),payloadCapacity,numel(payload)-payloadCapacity);
packet=waveform.frame(hex2dec('12'),1,payload,256);
packet(6)=1;
addresses=[32 36 40 44 48 52 56 64 68 72 76 80 84 88 92 96 100 104 108 ...
    128 132 140 144 148 152 156 168 172 176 180 184 188 192 196 200 204 208];
values=[hex2dec('504c4e31') 3 hex2dec('108') double(correction_image.crc32(tables)) ...
    1 1 1 1 1 2 1 sum(counts) 0 208 272 numel(tables) numel(lut) double(correction_image.crc32(lut)) 0 ...
    64 16 2048 1 2500 16 16 400000000 1 ~isempty(lut) 1 2 priWords 104 64 88 55 numel(schedule)/8];
for k=1:numel(addresses), packet(addresses(k)+(1:4))=encodeLE(values(k),'uint32');end
packet(161:168)=encodeLE(6400000000,'uint64');
packet(25:28)=0;
packet(25:28)=encodeLE(correction_image.crc32(packet(1:256)),'uint32');
end

function bytes=record(body)
bytes=[body;encodeLE(correction_image.crc32(body),'uint32')];
end

function bytes=encodeLE(values,kind)
bytes=typecast(cast(values(:),kind),'uint8');
bytes=bytes(:);
end
