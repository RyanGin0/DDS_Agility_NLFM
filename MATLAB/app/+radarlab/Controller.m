classdef Controller < handle
 properties
  Changed=[];
 end
 properties (SetAccess=private)
  Root; Config; Driver; State; Compiled=[]; Capture=[]; Analysis=[]; Instruments; Firmware;
  AnalysisOrigin=[];
  LoadedDigest=''; CaptureId=''; Folder=''; Log={}; Busy=false; Cancel=false;
  CaptureName=''; TransactionName=''; SavedUI=struct();
  DataRoot; LastError=''; LastReceipt=[]; Mock=false; LogFile=''; TransactionConfig=[];
  Connecting=false;
  EverHardwareContact=false; RiskUnknown=false;
  FpgaReceipt=[]; ScopeReceipt=[];
 end
 properties (Access=private)
  ConfigFiles; CaptureFiles; Refreshing=false; Stopping=false; InstrumentConfigError='';
 end
 methods
  function o=Controller(root,driver)
   root=radarlab.ConfigStore.textScalar(root,'应用目录',false);
   paths=radarlab.Paths.get(root);
   o.Root=root;o.Firmware=radarlab.capabilities(root);o.Config=radarlab.defaults();o.DataRoot=paths.data_dir;
   o.Config.expected_build_id=o.Firmware.expected_build_id;
   o.ConfigFiles=radarlab.ConfigStore(root);
   logRoot=paths.log_dir;try,if ~isfolder(logRoot),mkdir(logRoot);end
    o.LogFile=fullfile(logRoot,['session_' radarlab.id() '.log']);catch,end
   o.State=struct('fpga','DISCONNECTED','scope','DISCONNECTED','config','EDITED', ...
    'output','UNKNOWN','capture','NONE','version','未验证');
   if nargin<2,o.Driver=radarlab.Hardware(root);else,o.Driver=driver;o.Mock=isa(driver,'radarlab.MockHardware');end
   o.CaptureFiles=radarlab.CaptureStore(o.Mock);
   path=paths.user_config_file;
   if isfile(path)
    try
     p=o.ConfigFiles.load(path);candidate=p.config;
     dataRoot=o.DataRoot;
     if isfield(p,'data_root'),dataRoot=p.data_root;end
     o.Config=candidate;o.DataRoot=dataRoot;
     if isfield(p,'ui_state') && isstruct(p.ui_state),o.SavedUI=p.ui_state;end
     if isfield(o.SavedUI,'capture_name'),o.CaptureName=char(o.SavedUI.capture_name);end
    catch err,o.note(['配置恢复失败：' err.message]);end
   end
   o.Instruments=radarlab.InstrumentConfig.create(o.Config);
   try
    [o.Instruments,o.Config]=radarlab.InstrumentConfig.load(root,o.Config);
   catch err
    o.InstrumentConfigError=err.message;o.State.scope='CONFIG_ERROR';
    o.note(['仪器配置未载入，修正 instruments.json 后重开或重新应用配置：' err.message]);
   end
   o.Config.stitch_enabled=false;
   if isfield(o.SavedUI,'last_quality_file') && ~isempty(o.SavedUI.last_quality_file),o.Config.quality_file=char(o.SavedUI.last_quality_file);end
   if isempty(o.Config.quality_file) && isfield(o.SavedUI,'drafts') && isfield(o.SavedUI.drafts,'comp') && isfield(o.SavedUI.drafts.comp,'quality_file'),o.Config.quality_file=o.SavedUI.drafts.comp.quality_file;end
   if o.Mock,o.DataRoot=fullfile(paths.temporary_dir,'radarlab_mock',radarlab.id());end
   o.note('已启动；硬件状态未验证。没有连接、预加载或输出操作。');
  end
  function note(o,message)
   o.appendLog(message);
   o.refresh();
  end
  function refresh(o)
   % Do not recurse into a view callback, and never let view failure block STOP.
   if isempty(o.Changed) || o.Refreshing,return,end
   o.Refreshing=true;finish=onCleanup(@()o.endRefresh()); %#ok<NASGU>
   try,o.Changed();
   catch err
    o.appendLog(['界面刷新失败（控制器仍可操作）：' err.message]);
    try,warning('Radar:ViewRefresh','界面刷新失败：%s',err.message);catch,end
   end
  end
  function yes=can(o,action)
   idle=~o.Busy && ~o.Connecting && ~o.Stopping;stopped=strcmp(o.State.output,'STOPPED');connected=strcmp(o.State.fpga,'CONNECTED');
   switch action
    case 'stop',yes=~strcmp(o.State.fpga,'DISCONNECTED') || ~strcmp(o.State.output,'STOPPED');
    case {'edit','preview','loadconfig','defaults','map_comp_rf','selfcheck','instruments'},yes=idle && ~ismember(o.State.output,{'RUNNING','START_REQUESTED','STOP_REQUESTED'}) && ~(o.RiskUnknown && strcmp(o.State.output,'UNKNOWN'));
    case 'preload',yes=idle && connected && stopped && ~isempty(o.Compiled) && strcmp(radarlab.digest(o.Config),radarlab.digest(o.Compiled.config));
    case {'start','capture_output'},yes=idle && connected && stopped && strcmp(o.State.config,'PRELOADED') && strcmp(o.LoadedDigest,radarlab.digest(o.Config));if strcmp(action,'capture_output'),yes=yes && strcmp(o.State.scope,'CONNECTED');end
    case 'edit_scope',yes=idle;
    case 'read_scope',yes=idle && strcmp(o.State.scope,'CONNECTED');
    case 'apply_scope',yes=idle && strcmp(o.State.scope,'CONNECTED');
    case 'capture',yes=idle && strcmp(o.State.scope,'CONNECTED');
    case 'analyze',yes=idle && ~isempty(o.Capture) && ismember(o.State.capture,{'COMPLETE','PARTIAL'}) && strcmp(o.Capture.capture_id,o.CaptureId) && o.Capture.integrity.valid;
    case 'save',yes=idle && ~isempty(o.Capture);
    otherwise,yes=idle;
   end
  end
  function edit(o,c)
   assert(o.can('edit'),'Radar:Locked','请先停止输出并确认状态，再修改配置。');
   finish=o.beginBusy(); %#ok<NASGU>
   c=radarlab.ConfigStore.validateShape(c);c.stitch_enabled=false;
   c.expected_build_id=o.Firmware.expected_build_id;
   before=o.Config;o.Config=c;o.Compiled=[];o.LoadedDigest='';o.State.config='EDITED';
   o.retireChangedEndpoints(before,c);
   o.refresh();
  end
  function editScope(o,q)
   assert(o.can('edit_scope'),'Radar:Busy','请等待当前操作结束。');
   assert(isstruct(q) && isscalar(q),'Radar:Config','示波器配置必须为单个结构体。');
   finish=o.beginBusy(); %#ok<NASGU>
   before=o.Config;candidate=before;beforeDigest=radarlab.digest(before);
   compiledCurrent=~isempty(o.Compiled) && isfield(o.Compiled,'config') && ...
    strcmp(beforeDigest,radarlab.digest(o.Compiled.config));
   loadedCurrent=compiledCurrent && strcmp(o.State.config,'PRELOADED') && ...
    ~isempty(o.LoadedDigest) && strcmp(beforeDigest,o.LoadedDigest);
   if isfield(q,'scope_model') && ~strcmp(q.scope_model,before.scope_model)
    defaultsForModel=radarlab.InstrumentConfig.scopeDefaults(q.scope_model);
    modelFields=fieldnames(defaultsForModel);
    for k=1:numel(modelFields)
     key=modelFields{k};q.(key)=defaultsForModel.(key);
    end
   end
   names=fieldnames(q);defaults=radarlab.defaults();
   for j=1:numel(names)
    key=names{j};if ~startsWith(key,'scope_'),continue,end
    assert(isfield(defaults,key),'Radar:Config','未知示波器配置字段：%s',key);
    value=q.(key);expected=defaults.(key);
    if isnumeric(expected)
     validateattributes(value,{'numeric'},{'real','scalar','finite'},mfilename,key);
    elseif islogical(expected)
     assert(islogical(value) && isscalar(value),'Radar:Config','示波器开关 %s 必须为逻辑标量。',key);
    elseif ischar(expected)
     value=radarlab.ConfigStore.textScalar(value,key,true);
    elseif isstruct(expected)
     assert(isstruct(value),'Radar:Config','通道设置必须为结构数组。');
    end
    candidate.(key)=value;
   end
   % Commit the complete candidate only after all fields have passed validation.
   o.Config=candidate;
   if compiledCurrent,o.Compiled.config=candidate;end
   if loadedCurrent,o.LoadedDigest=radarlab.digest(candidate);
   elseif ~isempty(o.LoadedDigest),o.LoadedDigest='';o.State.config='STALE';end
   o.retireChangedEndpoints(before,candidate);
   o.refresh();
  end
  function preview(o)
   assert(o.can('preview'),'Radar:Locked','当前不允许预览。');
   o.checkFirmwareSelection();
   finish=o.beginBusy(); %#ok<NASGU>
   o.Compiled=[];o.LoadedDigest='';o.State.config='EDITED';
   candidate=o.Config;
   if strcmp(candidate.mode,'HOP'),candidate=radarlab.regenerate(candidate);end
   if strcmp(candidate.mode,'LFM') && ...
      (candidate.lfm_custom_channels || candidate.compensation_enabled) && ...
      candidate.comp_rf_auto && ~candidate.stitch_enabled
    candidate=radarlab.mapCompRF(candidate);
   end
   if strcmp(candidate.mode,'LFM') && (candidate.lfm_custom_channels || candidate.compensation_enabled || candidate.stitch_enabled)
    candidate=radarlab.syncLFM(candidate,'comp');
   end
   o.refresh();o.checkCancellation();
   compiled=radarlab.compile(candidate,o.Root);o.checkCancellation();
   compiled.config=candidate;o.Config=candidate;o.Compiled=compiled;
   o.State.config='COMPILED';o.note('离线编译与预览完成；没有访问硬件。');
  end
  function connectFpga(o)
   assert(o.can('connectFpga'),'Radar:Busy','连接或采集正在进行，请等待完成。');
   finish=o.beginBusy(); %#ok<NASGU>
   o.connectFpgaInternal();
  end
  function connectScope(o)
   assert(o.can('connectScope'),'Radar:Busy','连接或采集正在进行，请等待完成。');
   finish=o.beginBusy(); %#ok<NASGU>
   o.connectScopeInternal();
  end
  function connectAll(o)
   assert(~o.Busy && ~o.Connecting && ~o.Stopping,'Radar:Busy','连接或采集正在进行，请等待完成。');
   finish=o.beginBusy();o.Connecting=true;errors={}; %#ok<NASGU>
   for device={'FPGA','示波器'}
    for attempt=1:2
     o.note(sprintf('正在连接%s（第%d/2次）……',device{1},attempt));drawnow;
     try
      o.checkCancellation();
      if strcmp(device{1},'FPGA'),o.connectFpgaInternal();else,o.connectScopeInternal();end
      o.note([device{1} '连接及身份/状态检查成功。']);break
     catch e
      if o.Cancel,rethrow(e),end
      retry=radarlab.isTransientConnectionError(e);
      if attempt==1 && retry && ~strcmp(e.identifier,'Radar:ServiceUnavailable'),o.note([device{1} '临时通信失败，释放旧连接后重试：' e.message]);pause(.3);
      else,errors{end+1}=[device{1} '：' e.message];o.note([device{1} '连接失败；继续处理另一台设备。']);break,end
     end
    end
   end
   o.note(['连接结果：FPGA=' o.State.fpga '；示波器=' o.State.scope '。']);
   if ~isempty(errors),error('Radar:Connect','%s',strjoin(errors,newline));end
  end
  function disconnect(o,which)
   assert(~o.Busy && ~o.Connecting && ~o.Stopping,'Radar:Busy','请先停止并结束采集事务。');
   assert(ismember(which,{'fpga','scope'}),'Radar:Device','未知设备名称。');
   finish=o.beginBusy(); %#ok<NASGU>
   if strcmp(which,'fpga'),o.RiskUnknown=o.RiskUnknown || ismember(o.State.output,{'RUNNING','START_REQUESTED','STOP_REQUESTED'});end
   if strcmp(which,'fpga'),o.Driver.disconnectFpga();o.State.fpga='DISCONNECTED';o.State.output='UNKNOWN';o.State.version='未验证';o.LoadedDigest='';o.State.config='STALE';
   else,o.Driver.disconnectScope();o.State.scope='DISCONNECTED';o.ScopeReceipt=[];end
   o.note('连接已释放；断开网络不代表输出停止。');
  end
  function preload(o)
   assert(o.can('preload'),'Radar:Preload','先连接、确认停止并生成当前配置预览。');
   o.checkFirmwareSelection();
   finish=o.beginBusy(); %#ok<NASGU>
   o.checkModelCurrent();
   if isprop(o.Driver,'Progress'),o.Driver.Progress=@(message)o.note(message);end
   o.State.config='STALE';o.LoadedDigest='';
   try,r=o.Driver.preload(o.Compiled);o.checkCancellation();o.acceptStatus(r);assert(strcmp(o.State.output,'STOPPED'),'Radar:Preload','预加载后未确认停止');
    assert(isfield(r.status,'preloaded') && o.statusFlag(r.status.preloaded,'preloaded'),'Radar:Preload','未回读到预加载状态');
    o.LoadedDigest=radarlab.digest(o.Config);o.State.config='PRELOADED';o.note('当前波形已预加载，尚未启动输出。');
   catch err
    if ~o.Cancel && ~strcmp(err.identifier,'CWSequence:LocalPreflight'),o.State.output='UNKNOWN';o.RiskUnknown=true;end
    rethrow(err);
   end
  end
  function start(o)
   assert(o.can('start'),'Radar:Start','启动联锁未满足：连接、版本、停止状态和当前配置预加载均需确认。');
   o.checkFirmwareSelection();
   finish=o.beginBusy(); %#ok<NASGU>
   o.checkModelCurrent();
   o.requestStart();
  end
  function stop(o)
   % STOP may interrupt an owning transaction, but must not let its own view
   % callbacks open a new connection or clear that transaction's cancel flag.
   if o.Stopping,o.Cancel=true;return,end
   o.Stopping=true;finish=onCleanup(@()o.endStop()); %#ok<NASGU>
   
   o.EverHardwareContact=true;
   o.Cancel=true;o.State.output='STOP_REQUESTED';o.refresh();
   try,r=o.Driver.stop();o.acceptStatus(r);assert(strcmp(o.State.output,'STOPPED'),'Radar:Stop','停止回读未确认');o.note('停止已获响应并回读确认。');
   catch err,o.State.output='UNKNOWN';o.State.fpga='UNKNOWN';o.RiskUnknown=true;o.LastError=err.message;o.note(['停止命令未确认，FPGA 输出状态未知：' err.message]);end
   if ismember(o.State.capture,{'PREPARING','ARMED','WAITING_TRIGGER','RECEIVING'})
    o.State.capture='FAILED';o.Capture=[];o.Analysis=[];
    if ismethod(o.Driver,'cancelScope'),try,o.Driver.cancelScope();catch,end,end
   end
  end
  function readScopeSettings(o)
   assert(o.can('read_scope'),'Radar:Scope','请先连接示波器并等待当前操作结束');
   finish=o.beginBusy(); %#ok<NASGU>
   try
    r=o.Driver.readScopeSettings();o.checkCancellation();o.acceptScopeSettings(r);q=o.Config;
   catch err
    if isprop(o.Driver,'ScopeConnected') && ~o.Driver.ScopeConnected
     o.State.scope='ERROR';o.ScopeReceipt=[];
    end
    rethrow(err);
   end
   o.note(sprintf('已读取并同步示波器：时间范围 %.9g us，采样率 %.9g GSa/s，实际 %.0f 点；未应用设置或触发。',q.scope_range_s*1e6,q.scope_sample_rate_hz/1e9,q.scope_points));
  end
  function applyScope(o)
   assert(o.can('apply_scope'),'Radar:Scope','请先连接示波器并等待当前操作结束。');
   finish=o.beginBusy(); %#ok<NASGU>
   o.applyScopeInternal();
  end
  function capture(o,withOutput)
   if ~withOutput,o.captureCurrent();return,end
   action='capture_output';
   assert(o.can(action),'Radar:Capture','采集联锁未满足。请连接设备并预加载当前配置。');
   o.checkFirmwareSelection();
   o.checkModelCurrent();
   finish=o.beginBusy();
   o.Cancel=false;o.AnalysisOrigin=[];o.Capture=[];o.Analysis=[];o.LastError='';o.State.capture='PREPARING';
   o.CaptureId=radarlab.id();id=o.CaptureId;o.Folder='';o.refresh();
   q=o.Config;compiled=o.Compiled;
   o.TransactionConfig=q;o.TransactionName=strtrim(char(o.CaptureName));
   try
    o.checkCancellation();o.Folder=o.newFolder();o.checkCancellation();
    if isempty(compiled),compiled=radarlab.compile(q,o.Root);compiled.config=q;end
    o.applyScopeInternal();assert(~o.Cancel,'Radar:Cancelled','用户取消采集');
    q=o.Config;compiled=o.Compiled;o.TransactionConfig=q;
    o.Driver.armScope(id);o.State.scope='ARMED';o.State.capture='ARMED';o.note('示波器已进入新的单次采集等待状态。');
    if o.Cancel,error('Radar:Cancelled','用户取消采集');end
    o.requestStart();
    o.State.capture='WAITING_TRIGGER';o.refresh();beg=tic;
    timeout=q.scope_timeout_s;
    while ~o.Driver.scopeComplete()
     drawnow;pause(.03);
     if o.Cancel,error('Radar:Cancelled','用户取消采集');end
     if toc(beg)>timeout,error('Radar:Timeout','等待 %s 新触发超时；未使用上次采集数据。',radarlab.scopeTrigger(q));end
    end
    assert(~o.Cancel && strcmp(id,o.CaptureId),'Radar:Cancelled','采集已取消或事务已失效');
    postTriggerStatus=[];
    if strcmp(q.mode,'HOP'),postTriggerStatus=o.Driver.status();o.checkCancellation();end
    stopped=o.Driver.stop();o.acceptStatus(stopped);assert(strcmp(o.State.output,'STOPPED'),'Radar:Stop','采集结束后的停止未确认');
    o.note('示波器已完成新采集，FPGA 已停止；开始读取冻结记录。');
    o.State.capture='RECEIVING';o.refresh();o.checkCancellation();c=o.Driver.readScope(o.Folder);
    assert(~o.Cancel,'Radar:Cancelled','用户取消采集');
    assert(isfield(c,'capture_id') && strcmp(c.capture_id,id) && strcmp(o.CaptureId,id), ...
      'Radar:StaleCapture','返回数据不属于本次采集事务，已拒绝旧数据。');
    assert(isfield(c,'completion_verified') && c.completion_verified,'Radar:Incomplete','设备未提供新采集完成证据。');
    if isfield(c,'unavailable_channels') && ~isempty(c.unavailable_channels)
     for skipped=c.unavailable_channels,o.note(sprintf('CH%d没有当前记录，已跳过辅助通道；CH%d实测数据保留。',skipped.channel,q.scope_signal_channel));end
    end
    c.capture_name=o.TransactionName;c.config=q;c.compiled=compiled;c.config_digest=radarlab.digest(q);
    c.hardware_receipt=struct('fpga',o.FpgaReceipt,'scope',o.ScopeReceipt);c.created=char(datetime('now','Format','yyyy-MM-dd HH:mm:ss.SSS'));
    if strcmp(q.mode,'HOP'),c.hardware_receipt.fpga_after_capture=postTriggerStatus;end
    integrityConfig=radarlab.measurementConfig(q,compiled);
    integrityConfig=radarlab.hopTriggers(c,integrityConfig);
    c.measurement_config=integrityConfig;c.integrity=radarlab.integrity(c,integrityConfig);o.Capture=c;o.State.capture='COMPLETE';
    if isfield(c.integrity,'complete') && ~c.integrity.complete,o.State.capture='PARTIAL';end
    if ~c.integrity.valid,o.State.capture='FAILED';end
    o.State.scope='CONNECTED';o.note(['本次采集完成：' c.source ' / ' o.CaptureId]);
   catch err
    o.Capture=[];o.Analysis=[];o.State.capture='FAILED';if strcmp(err.identifier,'Radar:Timeout'),o.State.capture='TIMEOUT';end
    o.State.scope='ERROR';o.LastError=err.message;o.note(err.message);
    if ismethod(o.Driver,'cancelScope'),try,o.Driver.cancelScope();catch,end,end
   end
   finalState=o.State.capture;
   o.stop();
   o.State.capture=finalState;
   try,o.saveEvidenceInternal();catch err,o.LastError=err.message;o.note(['数据保存失败：' err.message]);end
   clear finish;
  end
  function captureCurrent(o)
   assert(o.can('capture'),'Radar:Capture','请连接示波器并等待当前操作结束');
   finish=o.beginBusy();o.Cancel=false;
   o.AnalysisOrigin=[];o.Capture=[];o.Analysis=[];o.LastError='';o.CaptureId=radarlab.id();o.Folder='';
   q=o.Config;o.TransactionConfig=q;o.TransactionName=strtrim(char(o.CaptureName));
   o.State.capture='RECEIVING';o.refresh();
   try
    o.checkCancellation();o.Folder=o.newFolder();o.checkCancellation();
    [~,triggerChannel]=radarlab.scopeTrigger(q);
    channels=unique([q.scope_signal_channel triggerChannel],'stable');
    if q.scope_capture_ch2,channels=unique([channels q.scope_monitor_channel],'stable');end
    c=o.Driver.readCurrentScope(o.Folder,o.CaptureId,channels);
    assert(~o.Cancel && strcmp(c.capture_id,o.CaptureId) && c.download_verified,'Radar:Download','当前记录下载失败或已取消');
    if isfield(c,'unavailable_channels') && ~isempty(c.unavailable_channels)
     for skipped=c.unavailable_channels,o.note(sprintf('CH%d没有当前记录，已跳过辅助通道；CH%d实测数据保留。',skipped.channel,q.scope_signal_channel));end
    end
    c.capture_name=o.TransactionName;c.config=q;c.compiled=o.Compiled;c.config_digest=radarlab.digest(q);
    c.hardware_receipt=struct('scope',o.ScopeReceipt);c.created=char(datetime('now'));
    reference=q;reference.measurement_reference_verified=false;
    reference.measurement_reference_note='当前示波器已有记录，尚未确认对应当前FPGA配置；不作本次波形质量验收';
    c.measurement_config=reference;c.integrity=radarlab.integrity(c,reference);
    o.Capture=c;o.State.capture='COMPLETE';if ~c.integrity.valid,o.State.capture='FAILED';end
    o.State.scope='CONNECTED';o.note('已读取示波器当前记录；未改采集设置、未触发、未操作 FPGA。');
   catch err
    o.Capture=[];o.State.capture='FAILED';o.LastError=err.message;
    % A partial/failed transfer retires the real driver's TCP stream. Keep
    % the view's connection badge and capture interlock in sync with it.
    if isprop(o.Driver,'ScopeConnected') && ~o.Driver.ScopeConnected
     o.State.scope='ERROR';o.ScopeReceipt=[];
    end
    o.note(err.message);
   end
   try,o.saveEvidenceInternal();catch err,o.LastError=err.message;o.note(['数据保存失败：' err.message]);end
  end
  function analyze(o)
   assert(o.can('analyze'),'Radar:Data','没有本次有效采集数据。');
   finish=o.beginBusy();
   o.Analysis=[];o.refresh();q=o.Capture.config;if isfield(o.Capture,'measurement_config'),q=o.Capture.measurement_config;end
   if ~isfield(o.Capture,'measurement_config'),q=radarlab.measurementConfig(q,o.Capture.compiled);end
   if ~isempty(o.AnalysisOrigin),q.pulse_start_s=o.AnalysisOrigin;q.analysis_origin_explicit=true;end
   o.checkCancellation();analysis=radarlab.analyze(o.Capture,q);o.checkCancellation();o.Analysis=analysis;o.note(['分析完成：' char(o.Analysis.status) '；来源 ' o.Capture.source]);
   clear finish;
  end
  function saveEvidence(o)
   assert(o.can('save'),'Radar:Busy','请等待采集完成后再保存实验。');
   finish=o.beginBusy(); %#ok<NASGU>
   o.saveEvidenceInternal();
  end
  function saveSession(o,config,ui)
   assert(~o.Busy && ~o.Connecting && ~o.Stopping,'Radar:Busy','请等待当前操作结束后保存设置。');
   finish=o.beginBusy(); %#ok<NASGU>
   paths=radarlab.Paths.get(o.Root);folder=fileparts(paths.user_config_file);
   if ~isfolder(folder),[ok,msg]=mkdir(folder);assert(ok,'Radar:Directory','无法创建设置目录：%s',msg);end
   o.ConfigFiles.save(paths.user_config_file,config,o.DataRoot,ui);
   o.saveActiveInstrumentSettings(config);
   o.SavedUI=ui;
   o.note('当前设置已自动保存，下次启动恢复；设备状态不会恢复为已连接或输出中。');
  end
  function saveConfig(o,path)
   assert(~o.Busy && ~o.Connecting && ~o.Stopping,'Radar:Busy','请等待当前操作结束后保存配置。');
   finish=o.beginBusy(); %#ok<NASGU>
   o.ConfigFiles.save(path,o.Config,o.DataRoot);
   paths=radarlab.Paths.get(o.Root);
   if strcmp(char(path),paths.user_config_file)
    o.saveActiveInstrumentSettings(o.Config);
   end
   o.note(['配置已保存：' char(path)]);
  end
  function loadConfig(o,path)
   assert(o.can('loadconfig'),'Radar:Locked','请先停止输出并等待当前操作结束，再载入配置。');
   finish=o.beginBusy(); %#ok<NASGU>
   record=o.ConfigFiles.load(path);
   candidate=record.config;candidate.stitch_enabled=false;
   for name=radarlab.InstrumentConfig.fields('scope')
    candidate.(name{1})=o.Config.(name{1});
   end
   radarlab.compile(candidate,o.Root);o.checkCancellation();
   before=o.Config;o.Config=candidate;o.Compiled=[];o.LoadedDigest='';o.State.config='EDITED';
   o.retireChangedEndpoints(before,candidate);
   o.note('配置已载入；原预加载已失效，未操作硬件。');
  end
  function json(~,path,value)
   % Compatibility entry point; serialization is owned by AtomicFile.
   radarlab.AtomicFile.writeJson(path,value);
  end
  function pollStatus(o)
   if o.Busy || o.Connecting || o.Stopping || ~strcmp(o.State.fpga,'CONNECTED'),return,end
   finish=o.beginBusy(); %#ok<NASGU>
   try
    r=o.Driver.status();o.checkCancellation();o.acceptStatus(r);
    if isfield(r.status,'preloaded') && ~r.status.preloaded
     o.LoadedDigest='';if strcmp(o.State.config,'PRELOADED'),o.State.config='STALE';end
    end
    o.refresh();
   catch err
    if o.Cancel,return,end
    o.RiskUnknown=o.RiskUnknown || ismember(o.State.output,{'RUNNING','START_REQUESTED','STOP_REQUESTED'});
    o.State.fpga='UNKNOWN';o.State.output='UNKNOWN';o.LoadedDigest='';o.State.config='STALE';
    o.LastError=err.message;o.note(['状态查询失败，输出状态未知：' err.message]);
   end
  end
  function setCaptureName(o,value)
   assert(~o.Busy && ~o.Connecting && ~o.Stopping,'Radar:Busy','请等待当前操作结束。');
   o.CaptureName=radarlab.ConfigStore.textScalar(value,'采集名称',true);
  end
  function setDataRoot(o,value)
   assert(~o.Busy && ~o.Connecting && ~o.Stopping,'Radar:Busy','请等待当前操作结束。');
   value=o.ConfigFiles.resolveDataRoot(value);radarlab.Paths.set(o.Root,'data_dir',value);
   o.DataRoot=value;o.refresh();
  end
  function setAnalysisOrigin(o,value)
   assert(~o.Busy && ~o.Connecting && ~o.Stopping,'Radar:Busy','请等待当前操作结束。');
   if ~isempty(value),validateattributes(value,{'numeric'},{'real','scalar','finite'});end
   o.AnalysisOrigin=value;o.Analysis=[];o.refresh();
  end
  function updateUIState(o,patch)
   patch=radarlab.ConfigStore.validateUI(patch);
   names=fieldnames(patch);
   for k=1:numel(names),o.SavedUI.(names{k})=patch.(names{k});end
  end
  function reportError(o,err)
   if isa(err,'MException'),message=err.message;
   else,message=radarlab.ConfigStore.textScalar(err,'错误信息',true);end
   o.LastError=message;o.note(['失败：' message]);
  end
  function result=runSelfcheck(o)
   assert(o.can('selfcheck'),'Radar:Busy','请先停止输出并等待当前操作结束后自检。');
   finish=o.beginBusy(); %#ok<NASGU>
   o.note('正在检查 MATLAB、函数库、波形功能和数据保存……');drawnow;
   o.checkCancellation();result=radarlab.selfcheck(o.Root,o.DataRoot);o.checkCancellation();
   o.note('自检完成。');
  end
  function setInstruments(o,document)
   % Apply one validated instrument selection. This never connects or starts.
   assert(o.can('instruments'),'Radar:Locked','请先停止输出，再修改仪器配置。');
   document=radarlab.InstrumentConfig.validate(document);
   candidate=radarlab.InstrumentConfig.apply(document,o.Config);
   finish=o.beginBusy(); %#ok<NASGU>
   radarlab.InstrumentConfig.save(o.Root,document);
   before=o.Config;
   current=~isempty(o.Compiled) && isfield(o.Compiled,'config') && ...
    strcmp(radarlab.digest(before),radarlab.digest(o.Compiled.config));
   loaded=current && strcmp(o.State.config,'PRELOADED') && ...
    strcmp(o.LoadedDigest,radarlab.digest(before));
   changedFpga=false;
   for key=radarlab.InstrumentConfig.fields('fpga')
    name=key{1};changedFpga=changedFpga || ~isequaln(before.(name),candidate.(name));
   end
   o.Config=candidate;o.Instruments=document;o.InstrumentConfigError='';
   if changedFpga
    o.Compiled=[];o.LoadedDigest='';o.State.config='EDITED';
   elseif current
    o.Compiled.config=candidate;
    if loaded,o.LoadedDigest=radarlab.digest(candidate);end
   end
   o.retireChangedEndpoints(before,candidate);
   o.note('仪器配置已保存；地址或型号变化后请重新连接。采集设置通过“应用采集设置”发送。');
  end
  function loadInstruments(o,path)
   document=radarlab.InstrumentConfig.read(path);
   o.setInstruments(document);
  end
  function saveInstruments(o,path)
   assert(~o.Busy && ~o.Connecting && ~o.Stopping,'Radar:Busy','请等待当前操作结束。');
   document=radarlab.InstrumentConfig.capture(o.Instruments,o.Config);
   if nargin<2,paths=radarlab.Paths.get(o.Root);path=paths.instruments_config_file;end
   radarlab.InstrumentConfig.write(path,document);
   o.Instruments=document;
  end
 end
 methods (Access=private)
  function connectFpgaInternal(o)
   o.checkFirmwareSelection();
   o.EverHardwareContact=true;
   o.RiskUnknown=o.RiskUnknown || ismember(o.State.output,{'RUNNING','START_REQUESTED','STOP_REQUESTED'});
   o.State.fpga='CONNECTING';o.State.version='未验证';o.LoadedDigest='';o.State.config='STALE';o.refresh();
   try
    o.checkCancellation();settings=radarlab.settings(o.Config,o.Root);r=o.Driver.connectFpga(settings);o.checkCancellation();o.LastReceipt=r;
    o.State.fpga='CONNECTED';o.State.version=['已匹配 PS ' o.Firmware.expected_build_id];o.acceptStatus(r);
    o.State.config='STALE';o.note('FPGA 握手和状态查询完成；必须重新预加载。');
   catch err
    if o.Cancel,o.State.fpga='UNKNOWN';rethrow(err),end
    o.State.fpga='ERROR';if contains(lower(err.identifier),'version')||contains(lower(err.message),'build'),o.State.fpga='VERSION_MISMATCH';end
    o.State.output='UNKNOWN';o.State.version='未验证 / 不匹配';rethrow(err);
   end
  end
  function connectScopeInternal(o)
   assert(isempty(o.InstrumentConfigError),'Radar:InstrumentConfig', ...
    '请修正 instruments.json 并重新打开或应用仪器配置：%s',o.InstrumentConfigError);
   o.State.scope='CONNECTING';o.refresh();
   try,o.checkCancellation();settings=radarlab.settings(o.Config,o.Root);receipt=o.Driver.connectScope(settings);o.checkCancellation();o.LastReceipt=receipt;o.ScopeReceipt=receipt;o.State.scope='CONNECTED';o.note('示波器身份查询成功。');
   catch err,o.ScopeReceipt=[];o.State.scope='ERROR';rethrow(err);end
  end
  function acceptStatus(o,r)
   assert(isstruct(r) && isscalar(r) && isfield(r,'status') && ...
    isstruct(r.status) && isscalar(r.status) && isfield(r.status,'hardware_fault'), ...
    'Radar:Status','设备响应缺少有效状态结构。');
   fault=o.statusFlag(r.status.hardware_fault,'hardware_fault');
   assert(~fault,'Radar:Status','设备报告硬件故障。');
   if isfield(r.status,'hardware_running'),running=o.statusFlag(r.status.hardware_running,'hardware_running');
   elseif isfield(r.status,'running'),running=o.statusFlag(r.status.running,'running');
   elseif isfield(r.status,'effective'),running=o.statusFlag(r.status.effective,'effective');
   else,error('Radar:Status','响应缺少可验证的运行状态');end
   if isfield(r.status,'preloaded'),o.statusFlag(r.status.preloaded,'preloaded');end
   o.LastReceipt=r;o.FpgaReceipt=r;
   if running,o.State.output='RUNNING';else,o.State.output='STOPPED';o.RiskUnknown=false;end
  end
  function folder=newFolder(o)
   [folder,archive]=o.CaptureFiles.newFolder(o.DataRoot,o.TransactionName,o.Config.mode);
   if ~isempty(archive),o.note(['同名采集：旧实验已归档到 ' archive]);end
  end
  function saveEvidenceInternal(o)
   if isempty(o.Folder),return,end
   o.refresh();drawnow;
   record=struct('capture_name',o.TransactionName,'capture_id',o.CaptureId, ...
    'state',o.State,'error',o.LastError,'mock',o.Mock,'config',o.TransactionConfig, ...
    'analysis_available',~isempty(o.Analysis));
   o.CaptureFiles.save(o.Folder,record,o.Capture,o.Analysis,o.Log);
   o.note(['实验记录已保存：' o.Folder]);
  end
  function finish=beginBusy(o)
   assert(~o.Busy && ~o.Connecting && ~o.Stopping,'Radar:Busy','当前已有操作正在执行。');
   o.Busy=true;o.Cancel=false;
   finish=onCleanup(@()o.endBusy());
  end
  function endBusy(o)
   o.Busy=false;o.Connecting=false;o.refresh();
  end
  function endRefresh(o),o.Refreshing=false;end
  function endStop(o),o.Stopping=false;o.refresh();end
  function checkCancellation(o)
   assert(~o.Cancel,'Radar:Cancelled','操作已被停止请求取消。');
  end
  function acceptScopeSettings(o,r)
   s=r.settings;q=o.Config;
   q.scope_range_s=10*s.timebase_scale_s;q.scope_position_s=s.timebase_position_s;
   q.scope_sample_rate_hz=s.sample_rate_hz;q.scope_points=s.acquire_points;
   signal=q.scope_signal_channel;
   row=s.channels([s.channels.channel]==signal);
   assert(numel(row)==1,'Radar:Scope','未获得 CH%d 设置',signal);
   q.scope_scale_v=row.scale_v;q.scope_offset_v=row.offset_v;q.scope_impedance=row.coupling;
   q.scope_channel_settings=s.channels([s.channels.channel]~=signal);
   q.scope_auto_points=s.acquire_points_auto;
     if isfield(s.trigger,'hysteresis')
      if startsWith(upper(s.trigger.hysteresis),'HSEN'),q.scope_trigger_hysteresis='HSENsitivity';
      else,q.scope_trigger_hysteresis='NORMal';end
     end
   if startsWith(upper(s.trigger.sweep),'TRIG'),q.scope_trigger_sweep='TRIGgered';
   elseif strcmpi(s.trigger.sweep,'AUTO'),q.scope_trigger_sweep='AUTO';
   else,error('Radar:Scope','未识别的触发扫描模式：%s',s.trigger.sweep);end
   channel=regexp(upper(s.trigger.source),'^CHAN(?:NEL)?([1-8])$','tokens','once');
   if strcmpi(s.trigger.source,'AUX')
    q.scope_trigger_source='AUX';
   else
    assert(~isempty(channel),'Radar:Scope','当前触发源 %s 暂不支持同步到页面，未修改页面参数',s.trigger.source);
    q.scope_trigger_source='CHANNEL';q.scope_trigger_channel=str2double(channel{1});
   end
   slope=upper(s.trigger.slope);
   if startsWith(slope,'POS'),q.scope_trigger_slope='POSitive';elseif startsWith(slope,'NEG'),q.scope_trigger_slope='NEGative';elseif startsWith(slope,'EITH'),q.scope_trigger_slope='EITHer';else,error('Radar:Scope','未识别的触发边沿');end
   q.scope_level_v=s.trigger.level_v;
   o.updateScopeDuringTransaction(q);o.ScopeReceipt=r;o.refresh();
  end
  function updateScopeDuringTransaction(o,candidate)
   beforeDigest=radarlab.digest(o.Config);
   compiledCurrent=~isempty(o.Compiled) && isfield(o.Compiled,'config') && ...
    strcmp(beforeDigest,radarlab.digest(o.Compiled.config));
   loadedCurrent=compiledCurrent && strcmp(o.State.config,'PRELOADED') && ...
    strcmp(beforeDigest,o.LoadedDigest);
   names=fieldnames(candidate);
   for k=1:numel(names)
    name=names{k};if startsWith(name,'scope_'),o.Config.(name)=candidate.(name);end
   end
   if compiledCurrent,o.Compiled.config=o.Config;end
   if loadedCurrent,o.LoadedDigest=radarlab.digest(o.Config);
   elseif ~isempty(o.LoadedDigest),o.LoadedDigest='';o.State.config='STALE';end
  end
  function retireChangedEndpoints(o,before,after)
   if ~isequaln(before.fpga_host,after.fpga_host) || ~isequaln(before.fpga_port,after.fpga_port) || ...
     ~isequaln(before.fpga_driver,after.fpga_driver) || ~isequaln(before.fpga_timeout_s,after.fpga_timeout_s)
    o.FpgaReceipt=[];o.State.fpga='DISCONNECTED';o.State.output='UNKNOWN';o.State.version='未验证';
    o.LoadedDigest='';o.State.config='STALE';o.Driver.disconnectFpga();
    o.note('FPGA 地址已修改；旧连接及预加载已释放，请重新连接。');
   end
   fields={'scope_host','scope_port','scope_model','scope_serial','scope_driver', ...
    'scope_channel_count','scope_nominal_bandwidth_hz','scope_clip_query', ...
    'scope_bandwidth_query','scope_signal_channel'};
   if any(cellfun(@(key)~isequaln(before.(key),after.(key)),fields))
    o.ScopeReceipt=[];o.State.scope='DISCONNECTED';o.Driver.disconnectScope();
    o.note('示波器地址或身份已修改；旧连接已释放，请重新连接后采集。');
   end
  end
  function appendLog(o,message)
   o.Log{end+1}=sprintf('%s  %s',char(datetime('now','Format','HH:mm:ss.SSS')),char(message));
   if numel(o.Log)>1000,o.Log=o.Log(end-999:end);end
   if isempty(o.LogFile),return,end
   try
    file=fopen(o.LogFile,'a','n','UTF-8');
    if file<0,return,end
    closeFile=onCleanup(@()fclose(file));fprintf(file,'%s\n',o.Log{end});
   catch
    % Logging is best-effort; the in-memory log remains available. In
    % particular, a full/unwritable disk must not prevent emergency STOP.
   end
  end
  function value=statusFlag(~,value,name)
   assert((islogical(value) || isnumeric(value)) && isreal(value) && ...
    isscalar(value) && isfinite(value) && (value==0 || value==1), ...
    'Radar:Status','设备状态字段 %s 必须为单个 0/1 值。',name);
   value=logical(value);
  end
  function applyScopeInternal(o)
   % capture() owns Busy while invoking this operation internally.
   assert(strcmp(o.State.scope,'CONNECTED'),'Radar:Scope','请先连接示波器。');
   settings=radarlab.settings(o.Config,o.Root);o.State.scope='CONFIGURING';o.refresh();
   try,o.checkCancellation();receipt=o.Driver.applyScope(settings);o.checkCancellation();o.LastReceipt=receipt;o.acceptScopeSettings(receipt);o.State.scope='CONNECTED';o.note('示波器设置已应用并回读，页面已同步实际采集参数。');
   catch err,o.State.scope='ERROR';rethrow(err);end
  end
  function requestStart(o)
   o.State.output='START_REQUESTED';o.refresh();
   try,o.checkCancellation();o.checkFirmwareSelection();
   catch err,if ~o.Cancel,o.State.output='STOPPED';end;rethrow(err);end
   try,r=o.Driver.start();o.checkCancellation();o.acceptStatus(r);assert(strcmp(o.State.output,'RUNNING'),'Radar:Start','未确认输出有效状态');o.note('启动响应及数字运行状态已确认；RF 质量尚未实测验证。');
   catch err,if ~o.Cancel,o.State.output='UNKNOWN';o.State.fpga='UNKNOWN';o.RiskUnknown=true;end;rethrow(err);end
  end
  function checkModelCurrent(o)
   if isempty(o.Compiled) || ~isfield(o.Compiled,'compensation_model_sha256') || isempty(o.Compiled.compensation_model_sha256),return,end
   path=o.Compiled.settings.quality_file;hash='';
   if isfile(path),file=fopen(path,'rb');if file>=0,clean=onCleanup(@()fclose(file));hash=lower(sha256_hex_compat(fread(file,inf,'*uint8')));clear clean;end,end
   if ~strcmpi(hash,o.Compiled.compensation_model_sha256)
    o.LoadedDigest='';o.State.config='STALE';o.refresh();
    error('Radar:ModelChanged','补偿模型已修改或缺失，请重新生成预览和预加载。');
   end
  end
  function checkFirmwareSelection(o)
   active=radarlab.capabilities(o.Root);
   assert(strcmp(active.selected_firmware,o.Firmware.selected_firmware) && ...
    active.expected_build_id32==o.Firmware.expected_build_id32, ...
    'Radar:FirmwareProfileChanged','固件选择已修改。请关闭并重新打开上位机，再连接和生成预览。');
  end
  function saveActiveInstrumentSettings(o,config)
   file=radarlab.Paths.get(o.Root).instruments_config_file;
   if isfile(file)
    try,document=radarlab.InstrumentConfig.read(file);
    catch err,o.note(['保留外部修改的仪器 JSON：' err.message]);return,end
    if ~isequaln(document,o.Instruments)
     o.note('仪器 JSON 已由外部修改，保留文件内容。重开上位机可加载新选择。');return
    end
   end
   document=radarlab.InstrumentConfig.capture(o.Instruments,config);
   radarlab.InstrumentConfig.save(o.Root,document);o.Instruments=document;
  end
 end
end
