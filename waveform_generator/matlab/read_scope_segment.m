function d = read_scope_segment(path,cfg)
%READ_SCOPE_SEGMENT 只读取 MAT 中指定通道/时间段；保留原始采样和仪器时间。
validateattributes(cfg.duration_us,{'numeric'},{'scalar','finite','positive'});
assert(isfile(path),'找不到采集文件：%s',path);
if H5F.is_hdf5(path)
    file=H5F.open(path);clean=onCleanup(@()H5F.close(file));
    ds=H5D.open(file,'/capture/channels');refs=H5D.read(ds);H5D.close(ds);name='';
    for j=1:size(refs,2)
        obj=H5R.dereference(file,'H5R_OBJECT',refs(:,j));group=H5I.get_name(obj);H5O.close(obj);
        if double(h5read(path,[group '/channel']))==cfg.channel,name=group;break;end
    end
    assert(~isempty(name),'文件没有 CH%d。',cfg.channel);
    fs=1/double(h5read(path,[name '/axis_interval_s']));
    info=h5info(path,[name '/time_s']);total=prod(info.Dataspace.Size);
    first=double(h5read(path,[name '/time_s'],[1 1],[1 1]));
    count=round(cfg.duration_us*1e-6*fs);start=ceil((cfg.origin_us*1e-6-first)*fs-1e-5)+1;
    assert(start>=1 && start+count-1<=total,'采集未覆盖指定完整时间段。');
    raw=h5read(path,[name '/voltage_v'],[start 1],[count 1]);v=single(raw(:));clear raw
    t0=double(h5read(path,[name '/time_s'],[start 1],[1 1]));
    last=double(h5read(path,[name '/time_s'],[start+count-1 1],[1 1]));
    assert(abs(last-t0-(count-1)/fs)<1e-12,'采集时间轴与采样间隔不符。');
    clear clean
else
    s=load(path,'capture');ids=cellfun(@(x)x.channel,s.capture.channels);
    j=find(ids==cfg.channel,1);assert(~isempty(j),'指定通道不存在。');c=s.capture.channels{j};
    fs=1/median(diff(c.time_s));first=c.time_s(1);count=round(cfg.duration_us*1e-6*fs);
    start=ceil((cfg.origin_us*1e-6-first)*fs-1e-5)+1;
    assert(start>=1 && start+count-1<=numel(c.time_s),'采集未覆盖指定完整时间段。');
    v=single(c.voltage_v(start:start+count-1));v=v(:);t0=c.time_s(start);
end
assert(isfinite(fs) && fs>0 && all(isfinite(v)) && count>=32,'无效采集数据。');
d=struct('file',char(path),'channel',cfg.channel,'fs',fs,'t0',t0, ...
    'voltage',v,'config',cfg,'sample_count',numel(v));
fprintf('CH%d，%d 原始点，%.3f GSa/s，起点 %.6f us\n',cfg.channel,numel(v),fs/1e9,t0*1e6);
end
