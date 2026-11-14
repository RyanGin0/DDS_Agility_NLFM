function result=nyquist(cfg,zones,transactionId)
%NYQUIST Preserve DEMO binary DPD1 0x11 stop/set/readback transaction.
% Call explicitly; this helper never restarts the waveform or retries a write.
validateattributes(zones,{'numeric'},{'vector','numel',2,'integer','>=',1,'<=',2});
validateattributes(transactionId,{'numeric'},{'scalar','integer','>=',1,'<=',4294967295});
payload=[le(zones(1));le(zones(2))];header=zeros(32,1,'uint8');
header(1:4)=uint8('DPD1');header(5)=1;header(7)=hex2dec('11');header(8)=1;header(9)=32;
header(13:16)=le(transactionId);header(17:20)=le(8);header(21:24)=le(correction_image.crc32(payload));
header(25:28)=le(correction_image.crc32(header));packet=[header;payload];begin=tic;
if isfield(cfg.fpga,'exchangeFcn'),raw=cfg.fpga.exchangeFcn(packet);else,raw=waveform.exchange(cfg,packet);end
r=waveform.response(raw);
if r.message_type==255,error('Waveform:NyquistRejected','Nyquist NACK %u; no restart.',r.status_code);end
if r.message_type~=hex2dec('92') || r.status_code~=0 || r.transaction_id~=uint32(transactionId) || numel(r.payload)~=16,error('Waveform:NyquistResponse','Expected matching NYQUIST_ACK.');end
values=zeros(4,1,'uint32');
for k=1:4
    b=uint32(r.payload((k-1)*4+(1:4)));
    values(k)=bitor(bitor(b(1),bitshift(b(2),8)),bitor(bitshift(b(3),16),bitshift(b(4),24)));
end
if ~isequal(values(1:2),uint32(zones(:))) || values(4)~=1,error('Waveform:NyquistResponse','Nyquist readback/safe-idle mismatch.');end
result=struct('zones',double(values(1:2).'),'server_elapsed_ms',values(3), ...
    'host_elapsed_s',toc(begin),'state','NYQUIST_VERIFIED_STOPPED','hardware_or_rf_acceptance',false);
end
function bytes=le(v)
bytes=uint8(bitand(bitshift(uint32(v),-[0;8;16;24]),255));
end
