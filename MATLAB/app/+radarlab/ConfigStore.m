classdef ConfigStore
 %CONFIGSTORE Versioned settings, validation and portable data paths.
 properties (SetAccess=private)
  Root
 end
 methods
  function o=ConfigStore(root)
   o.Root=char(root);
  end

  function record=load(o,path)
   record=jsondecode(fileread(path));
   assert(isstruct(record) && isscalar(record) && isfield(record,'schema') && ...
    isnumeric(record.schema) && isreal(record.schema) && isscalar(record.schema) && record.schema==1, ...
    'Radar:Schema','配置格式版本不支持。');
   assert(isfield(record,'config'),'Radar:Config','配置文件缺少 config。');
   cap=radarlab.capabilities(o.Root);
   if isfield(record,'compatible_build')
    build=radarlab.ConfigStore.textScalar(record.compatible_build,'固件版本',false);
    assert(any(strcmpi(build,cap.compatible_build_ids)),'Radar:ConfigVersion','配置对应的固件版本未登记。');
   end
   record.config=radarlab.ConfigStore.validateConfig(record.config,cap);
   % Old presets may contain another computer's data_root. The manifest wins.
   paths=radarlab.Paths.get(o.Root);record.data_root=paths.data_dir;
   if isfield(record,'ui_state'),record.ui_state=radarlab.ConfigStore.validateUI(record.ui_state);end
  end

  function save(o,path,config,dataRoot,ui)
   cap=radarlab.capabilities(o.Root);
   config=radarlab.ConfigStore.validateConfig(config,cap);
   o.resolveDataRoot(dataRoot);
   record=struct('schema',1,'config',config, ...
    'compatible_build',cap.expected_build_id,'updated',char(datetime('now')));
   if nargin>=5
    record.ui_state=radarlab.ConfigStore.validateUI(ui);
   end
   folder=fileparts(path);
   if ~isempty(folder) && ~isfolder(folder)
    [ok,message]=mkdir(folder);assert(ok,'Radar:Directory','无法创建配置目录：%s',message);
   end
   radarlab.AtomicFile.writeJson(path,record);
  end

  function value=resolveDataRoot(o,value)
   value=radarlab.ConfigStore.textScalar(value,'数据目录',false);
   paths=radarlab.Paths.get(o.Root);value=radarlab.Paths.resolve(paths.project_root,value);
   assert(~isfile(value),'Radar:Directory','数据目录路径已被普通文件占用：%s',value);
  end

 end

 methods (Static)
  function ui=validateUI(ui)
   assert(isstruct(ui) && isscalar(ui),'Radar:Config','界面状态必须为单个结构体。');
   for name={'capture_name','last_quality_file','preview_view','right_tab'}
    if isfield(ui,name{1}),ui.(name{1})=radarlab.ConfigStore.textScalar(ui.(name{1}),name{1},true);end
   end
   if isfield(ui,'drafts')
    assert(isstruct(ui.drafts) && isscalar(ui.drafts),'Radar:Config','界面草稿必须为单个结构体。');
    names=fieldnames(ui.drafts);
    for k=1:numel(names)
     draft=ui.drafts.(names{k});
     assert(isstruct(draft) && isscalar(draft),'Radar:Config','波形草稿必须为单个结构体。');
     if isfield(draft,'quality_file')
      ui.drafts.(names{k}).quality_file=radarlab.ConfigStore.textScalar(draft.quality_file,'补偿模型路径',true);
     end
    end
   end
  end

  function value=textScalar(value,label,allowEmpty)
   assert((ischar(value) && (isrow(value) || isempty(value))) || ...
    (isstring(value) && isscalar(value) && ~ismissing(value)), ...
    'Radar:Config','%s必须为单个文本值。',label);
   value=char(value);
   assert(~any(value==char(0)) && (allowEmpty || ~isempty(strtrim(value))), ...
    'Radar:Config','%s包含空路径或空字符。',label);
  end

  function candidate=validateShape(candidate)
   candidate=radarlab.upgradeConfig(candidate);
   defaults=radarlab.defaults();names=fieldnames(defaults);cap=radarlab.capabilities();
   assert(isstruct(candidate) && isscalar(candidate) && all(isfield(candidate,names)), ...
    'Radar:Config','保存配置缺少必要字段。');
   for k=1:numel(names)
    name=names{k};value=candidate.(name);expected=defaults.(name);
    if strcmp(name,'dwell_s') && isempty(value),candidate.(name)=NaN;continue,end
    if isnumeric(expected)
     if ismember(name,{'hop_table_hz','hop_custom_hz'})
      assert(isnumeric(value) && isreal(value) && numel(value)<=cap.hop_max_points && ...
       all(isfinite(value(:))) && all(value(:)>=cap.rf_band_hz(1) & value(:)<=cap.rf_band_hz(2)), ...
       'Radar:Config','频点表无效。');continue
     end
     if ismember(name,{'codes','hop_generated_codes'})
      validateattributes(value,{'numeric'},{'vector','nonempty','finite','integer','>=',1,'<=',cap.hop_max_points});
      assert(numel(value)<=cap.hop_max_points,'Radar:Config','跳频码数量超限。');continue
     end
     assert(isnumeric(value) && isreal(value) && numel(value)==numel(expected), ...
      'Radar:Config','配置字段 %s 类型或长度无效。',name);
     if ~strcmp(name,'dwell_s'),assert(all(isfinite(value(:))),'Radar:Config','配置字段 %s 非有限数。',name);end
    elseif ischar(expected)
     assert(ischar(value) && (isrow(value) || isempty(value)), ...
      'Radar:Config','配置字段 %s 必须为文本。',name);
    elseif islogical(expected)
     assert(islogical(value) && isscalar(value),'Radar:Config','配置字段 %s 必须为逻辑开关。',name);
    elseif iscell(expected)
     assert(iscell(value) && isequal(size(value),size(expected)), ...
      'Radar:Config','配置字段 %s 表格形状无效。',name);
    elseif isstruct(expected)
     assert(isstruct(value),'Radar:Config','配置字段 %s 必须为通道设置数组。',name);
    end
   end
   rows=candidate.compensation_channels;
   for row=1:2
    type=rows{row,1};
    assert(ischar(type) && isrow(type) && ismember(type,{'CW','LFM','NLFM'}), ...
     'Radar:Config','补偿通道类型无效。');
    for column=2:10
     value=rows{row,column};
     assert(isnumeric(value) && isreal(value) && isscalar(value) && isfinite(value), ...
      'Radar:Config','补偿通道表第 %d 行第 %d 列必须为有限数值标量。',row,column);
    end
    assert(islogical(rows{row,11}) && isscalar(rows{row,11}), ...
     'Radar:Config','补偿通道使能必须为逻辑标量。');
   end
  end

  function candidate=validateConfig(candidate,cap)
   if nargin<2,cap=radarlab.capabilities();end
   candidate=radarlab.ConfigStore.validateShape(candidate);
   % The JSON editor and saved experiment settings use one instrument schema.
   for kind={'fpga','scope'}
    names=radarlab.InstrumentConfig.fields(kind{1});settings=struct();
    for k=1:numel(names),settings.(names{k})=candidate.(names{k});end
    settings=radarlab.InstrumentConfig.validateSettings(kind{1},settings);
    for k=1:numel(names),candidate.(names{k})=settings.(names{k});end
   end
   assert(any(strcmpi(candidate.expected_build_id,cap.compatible_build_ids)),'Radar:ConfigVersion','配置的固件版本未登记。');
   candidate.expected_build_id=cap.expected_build_id;
   assert(ismember(candidate.mode,{'CW','LFM','NLFM','HOP'}),'Radar:Config','未知波形类型。');
   choices={ ...
    'frequency_input',{'DAC','RF'}; ...
    'h_boundary_policy',{'hold','strict'}; ...
    'hop_mode',{'sequence','random'}};
   for k=1:size(choices,1)
    name=choices{k,1};
    assert(ismember(candidate.(name),choices{k,2}),'Radar:Config', ...
     '配置字段 %s 的选项无效。',name);
   end
   advanced=strcmp(candidate.mode,'LFM') && (candidate.lfm_custom_channels || candidate.compensation_enabled || candidate.stitch_enabled);
   assert(candidate.pulse_s>0 && candidate.pri_s>0 && ...
    (advanced || strcmp(candidate.mode,'HOP') || candidate.pri_s>=candidate.pulse_s) && ...
    candidate.scope_range_s>0 && candidate.scope_sample_rate_hz>0 && candidate.scope_points>=128 && ...
    candidate.amplitude>=0 && candidate.amplitude<=1, ...
    'Radar:Config','保存配置的数值范围无效。');
  end
 end
end
