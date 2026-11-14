function bytes=control(plan,message,transaction,operation,epoch,schema,labCompact)
%CONTROL Reidentify an already compiled plan; query/STOP need no H or LUT.
if nargin<6,schema=2;end
if nargin<7,labCompact=false;end
if labCompact && schema~=3,error('Waveform:Schema3','Lab compact control requires schema3');end
if isempty(plan)
    bytes=waveform.frame(message,transaction,[],256);
    offsets=[32 36 48 52 64 68 128 132 136 140 144 148 152 156 168 188];
    values=[hex2dec('504C4E31') 2 operation epoch 1 1 64 16 0 512 64 2500 16 16 400000000 64];
    for i=1:numel(offsets),bytes(offsets(i)+(1:4))=typecast(uint32(values(i)),'uint8');end
    bytes(161:168)=typecast(uint64(6400000000),'uint8');
    if schema==3
        bytes(6)=1;bytes(37:40)=typecast(uint32(3),'uint8');
        bytes(145:148)=typecast(uint32(1),'uint8');bytes(189:192)=typecast(uint32(1),'uint8');
        bytes(193:208)=typecast(uint32([104 64 88 7]),'uint8');
        if labCompact
            bytes(141:144)=typecast(uint32(128),'uint8');
            bytes(205:208)=typecast(uint32(23),'uint8');
        end
    end
else
    bytes=uint8(plan(:));bytes(7)=uint8(message);bytes(13:16)=typecast(uint32(transaction),'uint8');
    bytes(49:52)=typecast(uint32(operation),'uint8');bytes(53:56)=typecast(uint32(epoch),'uint8');
end
bytes(25:28)=0;bytes(25:28)=typecast(correction_image.crc32(bytes(1:256)),'uint8');
end
