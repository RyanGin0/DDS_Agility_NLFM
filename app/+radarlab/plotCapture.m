function plotCapture(ax,c)
% Display bounded min/max pairs at their actual sample times; raw data intact.
t=c.time_s;y=c.voltage_v;n=numel(y);block=max(1,ceil(n/12000));ix=zeros(2*ceil(n/block),1);at=0;
for first=1:block:n
 last=min(n,first+block-1);[~,a]=min(y(first:last));[~,b]=max(y(first:last));
 pair=sort([first+a-1 first+b-1]);ix(at+(1:2))=pair;at=at+2;
end
ix=ix(1:at);plot(ax,t(ix)*1e6,y(ix));xlabel(ax,'原始时间 / us');ylabel(ax,'V');
title(ax,[c.source ' / ' c.capture_id '（显示分箱极值；原始数据完整保存）'],'Interpreter','none');
end
