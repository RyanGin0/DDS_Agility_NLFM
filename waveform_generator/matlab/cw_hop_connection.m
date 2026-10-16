function cfg=cw_hop_connection(workspaceRoot,host,port)
%DDS_CW_SEQUENCE_CONFIG Resolve an explicit, paired CWQ2 software candidate.
if nargin<2,host='192.168.1.10';end
if nargin<3,port=5001;end
s=waveform_config('defaults','nlfm');s.fpga_host=host;s.fpga_port=port;
cfg=waveform_config(s,workspaceRoot,true);
selection=fullfile(workspaceRoot,'delivery','pending_frequency_hopping.json');
assert(isfile(selection),'CWSequence:Build','CWQ2 配套交付尚未完成。');
selected=jsondecode(fileread(selection));manifest=char(selected.software_manifest);
assert(strcmp(selected.capability,'CWQ2') && isfile(manifest),'CWSequence:Build','无有效 CWQ2 软件清单。');
m=jsondecode(fileread(manifest));
assert(strcmp(m.status,'MATCHING_VITIS_2025_2_BUILD_PASS') && strcmp(m.purpose,'MatchingCandidate') && ...
 m.source_unchanged && m.application_memory_validation.retained_epoch_clear && ...
 m.application_map_validation.matches_elf_stack_symbols,'CWSequence:Build','CWQ2 软件身份检查未通过。');
validateattributes(m.application_build_id32,{'numeric'},{'scalar','integer','>=',1,'<=',4294967295});
assert(strcmpi(m.application_build_id,sprintf('0x%08X',uint32(m.application_build_id32))) && ...
 strcmpi(selected.application_build_id,m.application_build_id),'CWSequence:Build','CWQ2 build ID 不一致。');
cfg.fpga.expected_build_id=uint32(m.application_build_id32);
cfg.cw_delivery=struct('manifest',manifest,'build_id',m.application_build_id,'timing',char(selected.timing_status));
end
