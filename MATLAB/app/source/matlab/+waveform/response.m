function out=response(raw)
%RESPONSE Validate existing transport before trusting a response or its identity.
raw=uint8(raw(:));
if numel(raw)<32 || ~isequal(raw(1:4),uint8('DPD1')') || raw(5)~=1 || ~ismember(raw(6),uint8([0 1]))
    error('Waveform:Response','Invalid DPD1 response magic/version');
end
h=double(typecast(raw(9:10),'uint16'));n=double(typecast(raw(17:20),'uint32'));
if h~=32 || numel(raw)~=h+n || n>586368 || any(raw(11:12))
    error('Waveform:Response','Invalid response length/reserved bytes');
end
head=raw(1:h);expected=typecast(head(25:28),'uint32');head(25:28)=0;
if correction_image.crc32(head)~=expected || correction_image.crc32(raw(h+1:end))~=typecast(raw(21:24),'uint32')
    error('Waveform:Response','Response CRC failure');
end
out=struct('message_type',double(raw(7)),'transaction_id',typecast(raw(13:16),'uint32'), ...
    'status_code',typecast(raw(29:32),'uint32'),'payload',raw(h+1:end));
end
