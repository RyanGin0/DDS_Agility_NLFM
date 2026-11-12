function raw=frame(type,transaction,payload,headerBytes)
%FRAME Existing DPD1 little-endian transport; no hardware access.
if nargin<3,payload=uint8([]);end
if nargin<4,headerBytes=32;end
validateattributes(transaction,{'numeric'},{'scalar','integer','>=',1,'<=',2^32-1});
payload=uint8(payload(:));raw=zeros(headerBytes,1,'uint8');
raw(1:4)=uint8('DPD1');raw(5:8)=uint8([1 0 type 1]);
raw(9:10)=typecast(uint16(headerBytes),'uint8');
raw(13:16)=typecast(uint32(transaction),'uint8');raw(17:20)=typecast(uint32(numel(payload)),'uint8');
raw(21:24)=typecast(correction_image.crc32(payload),'uint8');raw(25:28)=typecast(correction_image.crc32(raw),'uint8');
raw=[raw;payload];
end
