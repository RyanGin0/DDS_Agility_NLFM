function raw=exchange(cfg,packet)
%EXCHANGE Exactly one request. Timeout never initiates an automatic resend.
if isfield(cfg.fpga,'exchangeFcn')
    raw=cfg.fpga.exchangeFcn(uint8(packet(:)));return
end
timeout=5;if isfield(cfg.fpga,'timeout_s'),timeout=cfg.fpga.timeout_s;end
client=tcpclient(cfg.fpga.host,cfg.fpga.port,'Timeout',timeout,'ConnectTimeout',timeout);
write(client,uint8(packet(:)),'uint8');started=tic;
head=receive(client,32,started,timeout);h=double(typecast(head(9:10),'uint16'));
n=double(typecast(head(17:20),'uint32'));
if h~=32 || n>586368,error('Waveform:Response','Invalid transport response size');end
raw=[head;receive(client,n,started,timeout)];
end
function result=receive(client,n,started,timeout)
result=zeros(n,1,'uint8');cursor=0;
while cursor<n
    if toc(started)>=timeout,error('Waveform:UnknownOutcome','Reply timeout: query status; do not automatically retry');end
    count=min(n-cursor,client.NumBytesAvailable);
    if count>0,result(cursor+(1:count))=read(client,count,'uint8');cursor=cursor+count;else,pause(.002);end
end
end
