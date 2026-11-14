function requireBuildIdentity(cfg,action)
%REQUIREBUILDIDENTITY Bind waveform mutations before any device request.
% Read-only diagnostics, STOP and DISARM remain available without a binding.
% The normal HELLO exchange separately verifies the supplied exact build ID.
mutations=["generate","apply","load","load_profiles","start","switch", ...
    "switch_profile","switch_group","measure_switch","arm"];
if ~ismember(lower(string(action)),mutations),return,end
if ~isfield(cfg,'fpga') || ~isstruct(cfg.fpga) || ~isscalar(cfg.fpga) || ...
        ~isfield(cfg.fpga,'expected_build_id')
    error('Waveform:BuildIdentity', ...
        'Bind fpga.expected_build_id from the final matching build_result.json before changing waveforms.');
end
value=cfg.fpga.expected_build_id;
if ~isnumeric(value) || ~isreal(value) || ~isscalar(value) || ~isfinite(value) || ...
        value<1 || value>4294967295 || value~=fix(value)
    error('Waveform:BuildIdentity','fpga.expected_build_id must be an explicit nonzero uint32 value.');
end
end
