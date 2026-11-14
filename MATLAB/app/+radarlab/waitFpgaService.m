function waitFpgaService(host,port,budget,probe)
% Bounded, read-only readiness wait. Never loads firmware or starts output.
if nargin<4,probe=@tcpProbe;end
started=tic;last='';
while toc(started)<budget
 try
  probe(host,port,max(.01,min(.5,budget-toc(started))));return
 catch err
  last=err.message;
 end
 drawnow;pause(min(.15,max(0,budget-toc(started))));
end
error('Radar:ServiceUnavailable','FPGA %s:%d 网络服务在 %.1f 秒内未就绪。请等待板卡完成 QSPI 自启动，检查网线、主机同网段地址、FPGA IP及PS服务。最后错误：%s',host,port,budget,last);
end
function tcpProbe(host,port,timeout)
client=tcpclient(host,port,'ConnectTimeout',max(1,timeout),'Timeout',max(1,timeout)); %#ok<NASGU>
clear client
end
