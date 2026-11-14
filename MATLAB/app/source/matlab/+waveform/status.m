function out=status(raw)
%STATUS Legacy manager payload plus schema3's actual hardware snapshot.
r=waveform.response(raw);
if r.message_type~=hex2dec('97') || r.status_code~=0 || ~ismember(numel(r.payload),[64 256])
    error('Waveform:Status','PLAN_STATUS_ACK failed: type=0x%02X status=%u payload=%d bytes.',r.message_type,r.status_code,numel(r.payload));
end
w=typecast(r.payload,'uint32');names={'boot_epoch','operation_id','plan_id','ram_generation', ...
 'publish_generation','active_generation','apply_count','run_state','ram_state','sealed','dirty','last_error','elapsed_ms'};
out=struct;for i=1:numel(names),out.(names{i})=w(i);end
out.mode=bitand(w(14),uint32(65535));out.active_profile_id=bitshift(w(14),-16);
out.base_coeff_fault=bitand(w(15),uint32(65535));out.correction_lut_fault=bitshift(w(15),-16);
if w(16)~=0,error('Waveform:Status','Reserved status word nonzero');end
out.schema=uint32(2);
if numel(w)==64
    out.schema=uint32(3);out.hardware_snapshot=w(17:64);
    s=out.hardware_snapshot;out.active_channel0_id=s(3);out.armed=s(20);out.active_channel1_id=s(21);
    out.hardware_operation_id=s(8);out.first_new_operation_id=s(17);
    out.first_valid_lane=[s(22) s(23)];out.last_valid_lane=[s(24) s(25)];
    out.synchronized_trigger_cycle=bitor(uint64(s(26)),bitshift(uint64(s(27)),32));
    out.accepted_external_count=s(28);out.rejected_external_count=s(29);
    out.waveform_generation_cycle=bitor(uint64(s(30)),bitshift(uint64(s(31)),32));
    out.hardware_status=s(9);out.command_status=s(32);
    out.timing_operation_id=s(16);
    out.accept_cycle=bitor(uint64(s(10)),bitshift(uint64(s(11)),32));
    out.last_old_cycle=bitor(uint64(s(12)),bitshift(uint64(s(13)),32));
    out.first_new_cycle=bitor(uint64(s(14)),bitshift(uint64(s(15)),32));
    out.timing_valid=out.hardware_status==0 && s(6)==0 && s(7)==0 && ...
        out.base_coeff_fault==0 && out.correction_lut_fault==0 && ...
        out.timing_operation_id~=0 && out.timing_operation_id==out.first_new_operation_id && ...
        out.timing_operation_id==out.hardware_operation_id && out.first_new_cycle>=out.accept_cycle;
    out.hardware_schema=s(33);out.armed_target_descriptor_id=s(34);
    out.armed_operation_id=s(35);out.armed_generation=s(36);
    out.snapshot_cycle=bitor(uint64(s(37)),bitshift(uint64(s(38)),32));
    % The PL may revoke a sealed plan on a runtime fault before the PS
    % transaction manager observes it. Keep both identities; PL wins here.
    out.manager_sealed=out.sealed;out.manager_dirty=out.dirty;
    out.manager_run_state=out.run_state;
    out.hardware_sealed=s(18)~=0;out.hardware_running=s(5)~=0;
    out.hardware_fault=s(6)~=0 || s(7)~=0;
    out.sealed=uint32(out.hardware_sealed && out.manager_sealed~=0);
    if ~out.hardware_sealed,out.dirty=uint32(1);end
    if out.hardware_fault,out.run_state=uint32(3);
    elseif out.run_state~=2 && ~out.hardware_running,out.run_state=uint32(0);end
    out.preloaded=out.sealed~=0 && out.dirty==0 && ~out.hardware_fault;
    out.effective=out.preloaded && out.hardware_running && out.ram_generation~=0 && s(4)==out.ram_generation;
    if out.hardware_fault,out.configuration_state='FAULT_RELOAD_REQUIRED';
    elseif ~out.preloaded,out.configuration_state='NOT_PRELOADED';
    elseif out.effective,out.configuration_state='EFFECTIVE';
    else,out.configuration_state='PRELOADED';end
end
end
