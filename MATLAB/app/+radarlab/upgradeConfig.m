function c=upgradeConfig(c)
% Add backward-compatible fields without overwriting a saved experiment.
assert(isstruct(c) && isscalar(c),'Radar:Config','配置必须为单个结构体。');
if isfield(c,'format_version')
 assert(isnumeric(c.format_version) && isscalar(c.format_version) && isequal(double(c.format_version),1), ...
  'Radar:ConfigVersion','不支持此配置版本；当前仅支持format_version=1。');
end
extra=struct('format_version',1,'hop_point_count',256,'hop_custom_table',false,'hop_custom_hz',[],'hop_mode','sequence','scope_trigger_channel',4,'scope_trigger_slope','NEGative','scope_capture_ch2',false,'scope_reference_plane','direct_dac', ...
 'lfm_custom_channels',false,'compensation_enabled',false,'stitch_enabled',false,'quality_file','', ...
 'stitch_start_mhz',100,'stitch_stop_mhz',500,'compensation_channels',{{ ...
 'LFM',100,300,50,0,.2,0,0,0,1,true; ...
 'LFM',300,500,50,40,.2,0,0,0,1,true}});
extra.nlfm_input='';extra.nlfm_compensation=false;
extra.frequency_input='DAC';extra.comp_rf_duration_s=500e-6; % Legacy files retain their frequency meaning.
extra.comp_rf_auto=false; % Existing manual/gapped experiments retain their timing.
extra.h_boundary_policy='hold';extra.comp_amp_policy='raw_fullscale';
names=fieldnames(extra);
for k=1:numel(names),if ~isfield(c,names{k}),c.(names{k})=extra.(names{k});end,end
if strcmp(c.comp_amp_policy,'smooth5_fullscale'),c.comp_amp_policy='raw_fullscale';end
assert(ismember(string(c.frequency_input),["RF","DAC"]),'Radar:FrequencyInput','频率输入必须明确选择RF或DAC');
rows=c.compensation_channels;
% MATLAB jsonencode flattens heterogeneous cell matrices column-major.
if iscell(rows) && isvector(rows) && numel(rows)==22,rows=reshape(rows,2,11);end
if iscell(rows) && numel(rows)==2 && all(cellfun(@iscell,rows))
 rows=vertcat(reshape(rows{1},1,[]),reshape(rows{2},1,[]));
end
assert(iscell(rows) && isequal(size(rows),[2 11]),'RadarLab:CompensationRows','补偿配置需要两路 × 11列参数。');
c.compensation_channels=rows;
if isfield(c,'codes') && ~isempty(c.codes) && isfield(c,'seed') && ...
  isfield(c,'hop_table_hz') && ~isempty(c.hop_table_hz)
 if ~isfield(c,'hop_preview_codes'),c.hop_preview_codes=radarlab.hopForecast(c.hop_mode,c.seed,c.codes,256,numel(c.hop_table_hz));end
 if ~isfield(c,'hop_generated_mode'),c.hop_generated_mode=c.hop_mode;end
 if ~isfield(c,'hop_generated_codes'),c.hop_generated_codes=c.codes;end
end
c=radarlab.InstrumentConfig.upgrade(c);
end
