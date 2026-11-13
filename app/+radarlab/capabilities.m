function cap=capabilities(root)
%CAPABILITIES Versioned frontend contract and historical firmware identity.
% No argument reads the local immutable capability file without requiring a
% valid installation, so connection/STOP paths can still obtain defaults.
% The local contract defines supported network protocol and waveform limits.
% It does not validate a matching BIT/ELF pair or certify the current source.
verifyBuild=nargin>0;
if ~verifyBuild,root=fileparts(fileparts(mfilename('fullpath')));end
paths=radarlab.Paths.get(root);file=paths.capabilities_file;
try
 cap=jsondecode(fileread(file));
 assert(isstruct(cap) && isscalar(cap) && cap.schema_version==1 && cap.capability_version==1);
 assert(ischar(cap.profile) && strcmp(cap.profile,'LAB2_schema3_CWQ2'));
 assert(ischar(cap.protocol) && ischar(cap.build_status));
 assert(ischar(cap.expected_build_id) && ~isempty(regexp(cap.expected_build_id,'^0x[0-9A-Fa-f]{8}$','once')));
 positive={'sample_rate_hz','timing_clock_hz','pri_max_s','pulse_min_s','pulse_max_s', ...
  'nlfm_cross_min_s','rf_split_hz','hop_max_points','hop_preview_count','max_seed'};
 for j=1:numel(positive)
  value=cap.(positive{j});assert(isnumeric(value) && isreal(value) && isscalar(value) && isfinite(value) && value>0);
 end
 for name={'dac_band_hz','rf_band_hz','rf_dac_band_hz','rf_lo_hz'}
  value=cap.(name{1});assert(isnumeric(value) && isreal(value) && numel(value)==2 && all(isfinite(value(:))) && value(1)>=0 && value(2)>value(1));
  cap.(name{1})=reshape(value,1,2);
 end
 assert(cap.pulse_min_s<=cap.pulse_max_s && cap.pulse_max_s<=cap.pri_max_s);
 assert(cap.nlfm_cross_min_s>=cap.pulse_min_s && cap.nlfm_cross_min_s<=cap.pulse_max_s);
 assert(cap.rf_split_hz>cap.rf_band_hz(1) && cap.rf_split_hz<cap.rf_band_hz(2));
 assert(cap.dac_band_hz(2)<=cap.sample_rate_hz/2);
 assert(all([cap.hop_max_points cap.hop_preview_count cap.max_seed]==fix([cap.hop_max_points cap.hop_preview_count cap.max_seed])));
 assert(cap.hop_max_points<=256 && cap.hop_preview_count==256 && cap.max_seed<=double(intmax('uint32')));
 cap.expected_build_id32=uint32(hex2dec(cap.expected_build_id(3:end)));
 cap.timing_tick_s=1/cap.timing_clock_hz;
catch cause
 err=MException('RadarLab:Capabilities','固件能力描述缺失或格式不兼容：%s',file);
 throwAsCaller(addCause(err,cause));
end
end
