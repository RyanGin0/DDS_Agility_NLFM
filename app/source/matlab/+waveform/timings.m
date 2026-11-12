function out=timings(cfg,operation)
%TIMINGS Read actual PL counter diagnostics, separately from TCP/UI duration.
% cfg.fpga.timingReader must provide a coherent same-clock snapshot from the
% matching V1_06 register binding. Unavailable data stays unavailable.
out=struct('available',false,'T_switch_digital_s',NaN,'T_gap_s',NaN,'T_switch_RF_s',NaN);
if ~isfield(cfg.fpga,'timingReader'),return,end
s=cfg.fpga.timingReader();
required={'operation_id','first_new_operation_id','accept_cycle','last_old_cycle','first_new_cycle', ...
    'clock_hz','samples_per_word','last_old_sample_index','first_new_sample_index','complete','provenance'};
if ~all(isfield(s,required)) || ~s.complete || s.operation_id~=operation || s.first_new_operation_id~=operation
    error('Waveform:Timing','Incomplete or mismatched accept/first word ownership');
end
if ~isa(s.accept_cycle,'uint64') || ~isa(s.last_old_cycle,'uint64') || ~isa(s.first_new_cycle,'uint64') || ...
        s.first_new_cycle<s.accept_cycle || s.first_new_cycle<s.last_old_cycle || ...
        s.clock_hz~=400e6 || s.samples_per_word~=16
    error('Waveform:Timing','Require ordered exact uint64 counters in the same 400MHz clock');
end
if s.last_old_sample_index<0 || s.last_old_sample_index>15 || s.first_new_sample_index<0 || s.first_new_sample_index>15
    error('Waveform:Timing','Invalid sample boundary tags');
end
out.available=true;out.snapshot=s;
out.T_switch_digital_s=double(s.first_new_cycle-s.accept_cycle)/s.clock_hz;
out.T_gap_s=max(0,(double(s.first_new_cycle-s.last_old_cycle)*16+ ...
    double(s.first_new_sample_index)-double(s.last_old_sample_index)-1)/(s.clock_hz*16));
out.counter_resolution_s=1/s.clock_hz;out.sample_resolution_s=1/(s.clock_hz*16);
end
