function r = lfm_toolkit_compression(d,cfg)
% 调用工具包 lfmPulseCompress；补零避免循环相关，Taylor 窗按原脉冲长度生成。
% 与工具包一致：窗作用于实测波形；主瓣为两侧第一谷点，再各外扩 5 点。
n=numel(d.voltage);M=2^nextpow2(2*n-1);
reference=zeros(M,1,'single');measured=reference;measured(1:n)=d.voltage;
f0=cfg.start_MHz*1e6;k=(cfg.stop_MHz-cfg.start_MHz)*1e6/(cfg.duration_us*1e-6);
for j=1:1048576:n
    ix=j:min(n,j+1048575);u=d.t0-cfg.origin_us*1e-6+(ix(:)-1)/d.fs;
    reference(ix)=cos(2*pi*(f0*u+0.5*k*u.^2));
end
names={'rectangular','taylor30'};r=struct();
for j=1:2
    w=zeros(M,1,'single');
    if j==1,w(1:n)=1;else,w(1:n)=taylorwin(n,4,-30);end
    cp=lfmPulseCompress(reference,measured,d.fs,w,false);a=abs(cp);clear cp
    [peak,p]=max(a);left=p;right=p;
    while left>1 && a(left-1)<a(left),left=left-1;end
    while right<numel(a) && a(right+1)<a(right),right=right+1;end
    left=max(1,left-5);right=min(numel(a),right+5);
    assert(left>1 && right<numel(a),'无法分辨脉压主瓣和旁瓣。');
    side=max(max(a(1:left-1)),max(a(right+1:end)));
    show=max(1,p-20*(right-left)):min(M,p+20*(right-left));
    r.(names{j})=struct('pslr_db',20*log10(double(side)/double(peak)), ...
        'delay_s',(show(:)-M/2-1)/d.fs,'relative_db',20*log10(max(double(a(show))/double(peak),realmin)));
    fprintf('%s PSLR = %.3f dB\n',names{j},r.(names{j}).pslr_db);
end
end
