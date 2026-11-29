`timescale 1ns/1ps
`default_nettype none
// Dual independent online sources. Frame timing is distinct from AXIS idle
// validity; first-new is acknowledged at the registered DAC boundary.
module waveform_engine #(parameter integer TILE0_TRIGGER=0) (
 input wire clk,resetn,physical_resetn,cmd_valid,input wire [1023:0] command,
 output reg cmd_done,output reg [2047:0] reply,
 input wire base_fault,correction_fault,trigger_in,
 input wire [2047:0] quality_data,input wire [7:0] quality_valid,
 input wire quality_running,quality_safe_idle,
 output wire [7:0] quality_ready,
 input wire [7:0] sink_ready,output wire [2047:0] sink_data,
 output wire [7:0] sink_valid,output wire [191:0] debug_trace
);
 localparam IDLE=0,WARM_WRITE=1,WARM_READ=2,WARM_VERIFY=3,LUT_WRITE=4,
            DRAIN=6,RESTART=7,WAIT_FIRST=8,WAIT_QUALITY=9,
            ACK_REPLY=10,LUT_READ=11,LUT_VERIFY=12,
            COMPACT_WRITE=13,COMPACT_READ=14,COMPACT_VERIFY=15,
            PREPARE_REQUEST=16,PREPARE_WAIT=17,PREPARE_LOAD=18,PREPARE_CALC=19,PREPARE_HEADS=20,
            CMD_LOOKUP=21,CMD_READ=22,CMD_CHECK=23,CMD_COMMIT=24,
            VERIFY_COMPARE=25,VERIFY_DECIDE=26,LUT_WRITE_DISPATCH=27,LUT_WRITE_LOCAL=28,CW_REPLY=29;
 localparam DRAIN_CYCLES=48;
 reg [4:0] state;
 reg [1023:0] cmd;
 reg [31:0] generation,compensation,schema;
 reg [1:0] mode;
 reg quality_mode_local;
 reg [31:0] ids[0:1],lengths[0:1],holds[0:1],lut_lengths[0:1];
 reg [11:0] segment_counts[0:1];
 reg [1:0] present;
 reg [2:0] b0[0:0],b1[0:0];
 reg [31:0] starts0[0:0],starts1[0:0],durations[0:0];
 reg [1:0] enables[0:0];
 reg [3:0] fine0[0:0],fine1[0:0];
 reg [4:0] tail0[0:0],tail1[0:0];
 reg [0:0] slots_present;
 reg [1:0] active_slot,target_slot;
 // Cold table access stops here. START prepares one execution record;
 // RESTART copies it atomically. Active waveform timing never indexes slots.
 reg [2:0] prepared_bank[0:1],active_bank[0:1];
 reg [31:0] prepared_id[0:1],active_id[0:1];
 reg [31:0] prepared_start[0:1],active_start[0:1];
 reg [31:0] prepared_start_previous[0:1],active_start_previous[0:1];
 reg [1:0] prepared_start_zero,active_start_zero;
 // Advance preparation by one word clock, not the actual output event.
 // Each retained copy drives one local current/queued payload lane.
 (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg [31:0] start_copies[0:1];
 (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg [287:0] payload_start_copies[0:1];
 reg [31:0] prepared_words[0:1],active_words[0:1];
 reg [31:0] prepared_last_word[0:1],active_last_word[0:1];
 reg [31:0] prepared_hold[0:1],active_hold[0:1];
 reg [11:0] prepared_segments[0:1],active_segments[0:1];
 reg [3:0] prepared_fine[0:1],active_fine[0:1];
 reg [4:0] prepared_tail[0:1],active_tail[0:1];
 reg [15:0] prepared_first_mask[0:1],active_first_mask[0:1];
 reg [15:0] prepared_tail_mask[0:1],active_tail_mask[0:1];
 reg [1:0] prepared_enable,active_enable;
 reg [31:0] prepared_period,prepared_period_last,active_period_last;
 reg execution_ready;
 reg sealed,running,published,legacy_quality,fault,armed;
 reg [31:0] ack_code;
 // Cold commands capture identity matches and entry conditions, then read a
 // narrow selected record. Trigger execution never visits these states.
 reg [1:0] cmd_id_match,cmd0_match,cmd1_match;
 reg [2:0] lookup0,lookup1;
 reg [1:0] lookup_slot;
 reg lookup0_valid,lookup1_valid,lookup_slot_valid,lookup_pair_valid;
 reg entry_safe_idle,entry_sealed,entry_generation;
 reg entry_static_valid,lookup_geometry_valid;
 // Validate packed geometry before truncating it into the execution record.
 // Widen both word counts before adding; malformed MMIO must not wrap a PRI.
 function automatic channel_fits(input [31:0] start_word,word_count,period,
  input [3:0] fine,input [4:0] tail);
  begin channel_fits=word_count!=0 &&
   ({1'b0,start_word,4'b0}+{1'b0,word_count,4'b0}-37'd16+fine+tail)<=
   {1'b0,period,4'b0};end
 endfunction
 reg [31:0] cold_code;
 reg [543:0] verify_actual,verify_expected;
 reg [16:0] verify_mismatch;
 reg verify_lut,verify_lut_last;
 reg [31:0] lut_expected;
 reg [15:0] lut_write_address;
 reg [31:0] lut_write_data;
 reg lut_write_channel;
 reg [1:0] channel_fired;
 reg [31:0] active_profile,active_operation;
 reg [31:0] frame_word,requested_operation,requested_profile;
 
 reg [31:0] trigger_accepted,trigger_rejected;
 reg [63:0] cycles,accept_cycle,last_old_cycle,last_current_cycle,first_new_cycle,trigger_cycle,generation_cycle;
 reg [31:0] timing_owner,first_owner,hardware_status;
 reg first_pending,event_accept_pulse,first_pulse,last_pulse,core_reset,core_stop,core_clear;
 reg [5:0] drain_left;
 reg [23:0] watchdog;
 reg [5:0] lut_copy_index;
 reg [1:0] warm_ch;
 reg cold_wr,meta_wr,verify_rd;
 reg [13:0] cold_addr;
 reg [3:0] cold_lane;
 reg [383:0] cold_data;
 reg [159:0] meta_data;
 reg compact_wr,compact_verify;
 reg [543:0] compact_data;
 wire [1087:0] compact_verify_data;
 wire [1:0] compact_verify_valid;
 wire [767:0] verify_data;
 wire [319:0] verify_meta;
 wire [1:0] verify_valid;
 wire [15:0] profile_ready;
 reg prepare_heads,commit_heads;
 reg [1:0] prepare_seen;
 wire [1:0] prepare_done,prepared_valid;
 wire [1:0] channel_active,phase_valid,phase_first,phase_last,channel_fault,underflow;
 wire [1:0] normal_phase_valid,normal_phase_first,normal_phase_last;
 wire [1023:0] phase_words,normal_phase_words;
 wire [511:0] amplitude_words,normal_amplitude_words;
 wire [63:0] phase_index,normal_phase_index;
 wire [1:0] channel_start;
 (* KEEP="TRUE", MAX_FANOUT=8 *) reg [1:0] phase_reset_seed;
 (* KEEP="TRUE", MAX_FANOUT=64 *) reg [1:0] phase_resetn;
 always @(posedge clk or negedge physical_resetn)begin
  if(!physical_resetn)begin phase_reset_seed<=0;phase_resetn<=0;end
  else begin
   phase_reset_seed<={2{resetn && !core_reset}};
   phase_resetn<=phase_reset_seed;
  end
 end
 wire runtime_enable=running && mode!=3 && !legacy_quality && !fault && state!=DRAIN;
 // Unqualified payload copies own data only; scalar channel_start still owns
 // acceptance, metadata, and the unchanged fault quarantine. STOP/transition
 // may leave one speculative payload load after validity has been removed.
 // Separating these copies removes host-command decode from 576 payload FFs
 // without adding a clock to any START, PRI, or output path.
 always @(posedge clk)begin
  for(integer c=0;c<2;c=c+1)begin
   if(!resetn)payload_start_copies[c]<=0;
   else if(state==RESTART)
    payload_start_copies[c]<={288{prepared_enable[c] && prepared_start_zero[c]}};
   else if(frame_word==active_period_last)
    payload_start_copies[c]<={288{runtime_enable && active_enable[c] && active_start_zero[c]}};
   else
    payload_start_copies[c]<={288{runtime_enable && !channel_fired[c] && active_enable[c] && frame_word==active_start_previous[c]}};
  end
 end
 // Strict metadata still observes same-cycle STOP/FAULT/transition gating.
 // Raw local copies may speculatively replace invalid payload but cannot emit.
 assign channel_start[0]=start_copies[0][0] && runtime_enable;
 assign channel_start[1]=start_copies[1][0] && runtime_enable;
 (* ASYNC_REG="TRUE" *) reg [2:0] trigger_sync;
 reg previous_trigger;
 wire trigger_edge=trigger_sync[2] && !previous_trigger;
 // STOP holds DRAIN until the entire data path is empty. This registered
 // phase-idle fact removes cross-channel active reduction from cold-command
 // global feedback. Live running/core_stop prevent stale-idle admission at
 // START or the edge that initiates a fault stop.
 reg phase_idle_q;
 always @(posedge clk)begin
  if(!resetn || core_reset)phase_idle_q<=0;
  else phase_idle_q<=!(|channel_active);
 end
 wire safe_idle=!running && phase_idle_q && !core_stop && state!=DRAIN && (!legacy_quality || quality_safe_idle);
 reg [2:0] matched0,matched1;
 reg [1:0] matched_slot;
 reg matched0_valid,matched1_valid,matched_slot_valid;
 always @*begin
  matched0=0;matched1=0;matched_slot=0;
  matched0_valid=0;matched1_valid=0;matched_slot_valid=0;
  for(integer i=0;i<2;i=i+1)begin
   if(cmd0_match[i])begin matched0=i;matched0_valid=1;end
   if(cmd1_match[i])begin matched1=i;matched1_valid=1;end
  end
  for(integer i=0;i<1;i=i+1)
   if(slots_present[i] && cmd_id_match[b0[i]])begin matched_slot=i;matched_slot_valid=1;end
 end
 generate for(genvar c=0;c<2;c=c+1)begin:g_channel
  wire [2:0] profile_index={1'b0,active_bank[c][2:1]};
  parallel_phase_generator #(.PROFILE_COUNT(1),.LOCAL_START_COPIES(1),.LOCAL_PAYLOAD_COPIES(1),.EARLY_COMMIT(1)) u_phase (
   .wave_clk(clk),.resetn(phase_resetn[c]),.ce(1'b1),
   .agile_layout(1'b0),.quality_mode(quality_mode_local),
   .compact_wr(compact_wr && warm_ch==c),.compact_addr(cold_addr),.compact_data(compact_data),
   .compact_verify(compact_verify && warm_ch==c),.compact_verify_addr(cold_addr),
   .compact_verify_data(compact_verify_data[c*544+:544]),.compact_verify_valid(compact_verify_valid[c]),
   .cold_wr(cold_wr && warm_ch==c),.cold_addr(cold_addr),.cold_lane(cold_lane),.cold_data(cold_data),
   .meta_wr(meta_wr && warm_ch==c),.meta_addr(cold_addr),.meta_data(meta_data),
   .verify_rd(verify_rd && warm_ch==c),.verify_addr(cold_addr),.verify_lane(cold_lane),
   .verify_data(verify_data[c*384+:384]),.verify_meta(verify_meta[c*160+:160]),.verify_valid(verify_valid[c]),
   .start(channel_start[c]),.start_copies(start_copies[c]),.payload_start_copies(payload_start_copies[c]),.profile_index(profile_index),
   .prepare(prepare_heads && prepared_enable[c]),.prepare_profile({1'b0,prepared_bank[c][2:1]}),
   .prepare_done(prepare_done[c]),.prepared_valid(prepared_valid[c]),.commit_prepared(commit_heads && active_enable[c]),
   .commit_early(state==RESTART && prepared_enable[c]),
   .segment_count(active_segments[c]),.total_words(active_words[c]),
   .stop(core_stop),.clear_fault(core_clear),.profile_ready(profile_ready[c*8+:8]),
   .active(channel_active[c]),.phase_word(normal_phase_words[c*512+:512]),.amplitude_word(normal_amplitude_words[c*256+:256]),
   .out_valid(normal_phase_valid[c]),.out_first(normal_phase_first[c]),.out_last(normal_phase_last[c]),.word_index(normal_phase_index[c*32+:32]),
   .underflow(underflow[c]),.fault(channel_fault[c]));
 end endgenerate
 wire cw_mode=mode==3;
 wire cw_done,cw_sealed,cw_running,cw_ready,cw_valid,cw_first,cw_fault,cw_path;
 wire [31:0] cw_status,cw_index,cw_accepted,cw_rejected,cw_event;
 wire [7:0] cw_code,cw_point;
 wire cw_random,cw_has_current;wire [8:0] cw_point_count,cw_sequence_length;wire [31:0] cw_seed,cw_rng;wire [15:0] cw_gain;
 wire cw_await_output_status=cw_has_current && (!published || first_owner!=cw_event);
 wire [511:0] cw_phases;wire [63:0] cw_trigger_cycle,cw_cycles;
 wire cw_request=state==IDLE && cmd_valid && command[31:0]>=32 && command[31:0]<=37;
 wire cw_command=cw_request && (command[31:0]!=32 || safe_idle);
 // Capture cold dispatch before it controls every CW lane. Keep a BEGIN
 // pending until its result commits: stale parent mode/fault must not stop
 // the child while it validates the new request. A rejection changes neither
 // the parent binding nor its fault state.
 reg cw_command_q,cw_begin_pending;
 always @(posedge clk)begin
  if(!resetn)begin cw_command_q<=0;cw_begin_pending<=0;end
  else begin
   cw_command_q<=cw_command;
   if(cw_command && command[31:0]==32)cw_begin_pending<=1;
   else if(state!=CW_REPLY || cw_done)cw_begin_pending<=0;
  end
 end
 cw_hop_controller u_cw(.clk(clk),.resetn(resetn),
  .stop((!cw_mode && !cw_begin_pending) || core_stop),.fault_in(cw_mode && fault && !cw_begin_pending),.trigger_edge(trigger_edge && cw_mode),
  .output_ack(first_boundary_capture_event),.cmd_valid(cw_command_q),.command({cmd[1023:32],26'b0,cmd[5:0]}),.cmd_done(cw_done),.cmd_status(cw_status),
  .sealed(cw_sealed),.running(cw_running),.ready(cw_ready),.valid(cw_valid),.first(cw_first),.fault(cw_fault),
  .path(cw_path),.gain(cw_gain),.phases(cw_phases),.word_index(cw_index),.accepted(cw_accepted),.rejected(cw_rejected),
  .event_id(cw_event),.sequence_index(cw_code),.point_index(cw_point),.trigger_cycle(cw_trigger_cycle),.cycles(cw_cycles),
  .random_mode(cw_random),.has_current(cw_has_current),.point_count(cw_point_count),.sequence_length(cw_sequence_length),.random_seed(cw_seed),.rng_state(cw_rng));
 generate for(genvar ch=0;ch<2;ch=ch+1)begin:g_cw_select
  assign phase_words[ch*512+:512]=cw_mode?cw_phases:normal_phase_words[ch*512+:512];
  assign amplitude_words[ch*256+:256]=cw_mode?{16{cw_gain}}:normal_amplitude_words[ch*256+:256];
  assign phase_index[ch*32+:32]=cw_mode?cw_index:normal_phase_index[ch*32+:32];
  assign phase_valid[ch]=cw_mode?(cw_valid && cw_path==ch):normal_phase_valid[ch];
  assign phase_first[ch]=cw_mode?(cw_first && cw_path==ch):normal_phase_first[ch];
  assign phase_last[ch]=cw_mode?1'b0:normal_phase_last[ch];
 end endgenerate
 // LAB QUALITY retains the proven schema3 F/K, sample alignment and correction
 // pipeline. Its two single-read LUT banks replace the duplicated legacy BD
 // path; schema2 QUALITY is explicitly rejected by BEGIN below.
 // Each table is 16 banks x 4096 x 32, with a bank-local request,
 // registered BRAM output and registered four-bank selection. The two tables
 // retain the original total capacity; none is replicated per agile slot.
 reg [15:0] lut_index[0:1];reg [31:0] lut_hold_count[0:1];
 wire [31:0] lut_q[0:1];
 wire [1:0] lut_result_valid;
 (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg [15:0] table_enable_local[0:1];
 (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg [15:0] cold_read_local[0:1];
 always @(posedge clk)begin
  for(integer c=0;c<2;c=c+1)begin
   if(!resetn)begin table_enable_local[c]<=0;cold_read_local[c]<=0;end
   else begin
    cold_read_local[c]<={16{state==LUT_WRITE_DISPATCH}};
    if(state==IDLE && cmd_valid && command[31:0]==2 && safe_idle && !(command[2*32+:32]==0 && command[4*32+:32]==2))
     table_enable_local[c]<={16{command[3*32+:32]!=0}};
   end
  end
 end
 generate for(genvar bank=0;bank<2;bank=bank+1)begin:g_correction_read
  wire runtime_read=phase_valid[bank] && !legacy_quality;
  wire [15:0] read_address=phase_first[bank]?16'd0:lut_index[bank];
  channel_correction_memory #(.LOCAL_COLD_COPIES(1)) u_table(
   .clk(clk),.clear(!resetn || core_reset),
   .wr_enable(state==LUT_WRITE_DISPATCH && lut_write_channel==bank),
   .wr_address(lut_write_address),.wr_data(lut_write_data),
   .rd_enable(runtime_read),.rd_address(read_address),
   .runtime_enable_local(table_enable_local[bank]),
   .cold_read_local(cold_read_local[bank]),.cold_address(lut_write_address),
   .rd_data(lut_q[bank]),.rd_valid(lut_result_valid[bank]));
 end endgenerate
 // Payload advances unconditionally; small local validity pipelines contain
 // resets. LUT requests and every phase/amp/index/valid token take six
 // consumer edges to reach lookup6/lut_local, one more than revision 1.
 // Declared RESTART -> actual DAC frame origin is now 34 cycles (one added final LUT selection register).
 (* KEEP="TRUE" *) reg [1:0] pipeline_clear;
 always @(posedge clk) pipeline_clear<={2{!resetn || core_reset}};
 reg [511:0] lookup_phase[0:1],lookup_phase2[0:1];
 reg [255:0] lookup_amp[0:1],lookup_amp2[0:1];
 reg [31:0] lookup_index[0:1],lookup_index2[0:1];
 reg [511:0] lookup_phase3[0:1],lookup_phase4[0:1],lookup_phase5[0:1],lookup_phase6[0:1];
 reg [255:0] lookup_amp3[0:1],lookup_amp4[0:1],lookup_amp5[0:1],lookup_amp6[0:1];
 reg [31:0] lookup_index3[0:1],lookup_index4[0:1],lookup_index5[0:1],lookup_index6[0:1];
 reg [1:0] lookup_valid,lookup_valid2,lookup_valid3,lookup_valid4,lookup_valid5,lookup_valid6;
 // Commit retained local selectors at RESTART. The coarse payload mux has
 // one two-bit selector per output sample; the fine mux one per DAC lane.
 (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg [1:0] coarse_local[0:1][0:31][0:5];
 (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg [1:0] fine_local[0:1][0:15][0:5];
 (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg [3:0] alignment_fine_seed[0:1][0:47];
 generate for(genvar c=0;c<2;c=c+1)begin:g_alignment_seed
  for(genvar g=0;g<48;g=g+1)begin:g_group
   always @(posedge clk)alignment_fine_seed[c][g]<=prepared_fine[c];
  end
 end endgenerate
 (* KEEP="TRUE" *) reg [31:0] lut_local[0:1][0:3];
 reg [15:0] mult_a[0:1][0:15],mult_b[0:1][0:15];
 (* use_dsp="yes" *) reg [31:0] compensation_product[0:1][0:15];
 reg [31:0] compensation_result[0:1][0:15];
 reg [511:0] compensation_phase[0:1],compensation_phase2[0:1],compensation_phase3[0:1],corrected_phase[0:1];
 reg [255:0] bypass0[0:1],bypass1[0:1],bypass2[0:1],corrected_gain[0:1];
 reg [15:0] unity0[0:1],unity1[0:1],unity2[0:1];
 reg [31:0] compensation_index[0:1],compensation_index2[0:1],compensation_index3[0:1],corrected_index[0:1];
 reg [1:0] compensation_valid,compensation_valid2,compensation_valid3,corrected_valid;
 reg [511:0] previous_phase[0:1];reg [255:0] previous_amp[0:1];
 reg [15:0] previous_mask[0:1];
 reg [1023:0] align_phase[0:1];reg [511:0] align_gain[0:1];reg [31:0] align_mask[0:1];
 reg [511:0] shifted_phase[0:1];reg [255:0] shifted_gain[0:1];
 reg [15:0] shifted_mask[0:1];
 reg [31:0] align_index,shifted_index;
 reg [15:0] mask_pipe[0:1][0:9];reg [255:0] gain_pipe[0:1][0:9];
 reg [31:0] index_pipe[0:9];
 wire [511:0] dds_samples;
 wire [31:0] dds_valid;
 always @(posedge clk)begin
  align_index<=corrected_valid[0]?corrected_index[0]:corrected_index[1];
  shifted_index<=align_index;
  index_pipe[0]<=shifted_index;for(integer p=1;p<10;p=p+1)index_pipe[p]<=index_pipe[p-1];
 end
 reg [8:0] rf_event_count,rf_uploaded,rf_cursor;
 reg rf_owner;
 (* ram_style="distributed" *) reg [33:0] rf_events[0:255];
 reg [15:0] rf_mask_pipe[0:9];
 wire [8:0] rf_lookup=phase_first[0] ? 9'd0 : rf_cursor;
 wire [33:0] rf_event=rf_events[rf_lookup[7:0]];
 wire rf_match=rf_lookup<rf_event_count && phase_index[31:0]=={14'b0,rf_event[33:16]};
 always @(posedge clk)begin
  if(!resetn || core_reset)begin
   rf_cursor<=0;rf_owner<=0;
  end else if(phase_valid[0])begin
   if(rf_match)begin rf_cursor<=rf_lookup+1'b1;rf_owner<=rf_event[15];end
   else if(phase_first[0])begin rf_cursor<=0;rf_owner<=0;end
  end
  rf_mask_pipe[0]<=rf_match ? rf_event[15:0] : {16{!phase_first[0] && rf_owner}};
  for(integer p=1;p<10;p++)rf_mask_pipe[p]<=rf_mask_pipe[p-1];
 end
 generate for(genvar c=0;c<2;c=c+1)begin:g_pipeline
  wire [15:0] band_mask=c==0 ? ~rf_mask_pipe[9] : rf_mask_pipe[9];
  wire [15:0] current_mask=corrected_valid[c] ?
    ((corrected_index[c]==active_last_word[c]?active_tail_mask[c]:16'hffff) &
      (rf_event_count==0 ? 16'hffff : band_mask)):16'd0;
  wire [31:0] fine_mask=align_mask[c]<<active_fine[c][1:0];
  always @(posedge clk)begin
   lookup_phase[c]<=phase_words[c*512+:512];lookup_amp[c]<=amplitude_words[c*256+:256];lookup_index[c]<=phase_index[c*32+:32];
   lookup_phase2[c]<=lookup_phase[c];lookup_amp2[c]<=lookup_amp[c];lookup_index2[c]<=lookup_index[c];
   lookup_phase3[c]<=lookup_phase2[c];lookup_phase4[c]<=lookup_phase3[c];lookup_phase5[c]<=lookup_phase4[c];lookup_phase6[c]<=lookup_phase5[c];
   lookup_amp3[c]<=lookup_amp2[c];lookup_amp4[c]<=lookup_amp3[c];lookup_amp5[c]<=lookup_amp4[c];lookup_amp6[c]<=lookup_amp5[c];
   lookup_index3[c]<=lookup_index2[c];lookup_index4[c]<=lookup_index3[c];lookup_index5[c]<=lookup_index4[c];lookup_index6[c]<=lookup_index5[c];
   for(integer g=0;g<4;g=g+1)lut_local[c][g]<=lut_result_valid[c]?lut_q[c]:32'hffff0000;
   compensation_index[c]<=lookup_index6[c];compensation_index2[c]<=compensation_index[c];
   compensation_index3[c]<=compensation_index2[c];corrected_index[c]<=compensation_index3[c];
   compensation_phase2[c]<=compensation_phase[c];compensation_phase3[c]<=compensation_phase2[c];corrected_phase[c]<=compensation_phase3[c];
   bypass1[c]<=bypass0[c];bypass2[c]<=bypass1[c];unity1[c]<=unity0[c];unity2[c]<=unity1[c];
   previous_phase[c]<=corrected_phase[c];previous_amp[c]<=corrected_gain[c];
   for(integer l=0;l<16;l=l+1)begin
    mult_a[c][l]<=lookup_amp6[c][l*16+:16];mult_b[c][l]<=lut_local[c][l/4][31:16];
    compensation_product[c][l]<=mult_a[c][l]*mult_b[c][l];
    compensation_result[c][l]<=compensation_product[c][l];
    compensation_phase[c][l*32+:32]<=lookup_phase6[c][l*32+:32]+{lut_local[c][l/4][15:0],16'b0};
    unity0[c][l]<=lut_local[c][l/4][31:16]==65535 || lookup_amp6[c][l*16+:16]==65535;
    bypass0[c][l*16+:16]<=lut_local[c][l/4][31:16]==65535?lookup_amp6[c][l*16+:16]:lut_local[c][l/4][31:16];
    corrected_gain[c][l*16+:16]<=unity2[c][l]?bypass2[c][l*16+:16]:compensation_result[c][l][31:16];
   end
   gain_pipe[c][0]<=shifted_gain[c];for(integer p=1;p<10;p=p+1)gain_pipe[c][p]<=gain_pipe[c][p-1];
   if(pipeline_clear[c])begin
    lookup_valid[c]<=0;lookup_valid2[c]<=0;lookup_valid3[c]<=0;lookup_valid4[c]<=0;lookup_valid5[c]<=0;lookup_valid6[c]<=0;compensation_valid[c]<=0;compensation_valid2[c]<=0;compensation_valid3[c]<=0;corrected_valid[c]<=0;
    lut_index[c]<=0;lut_hold_count[c]<=0;previous_mask[c]<=0;align_mask[c]<=0;shifted_mask[c]<=0;
    for(integer p=0;p<10;p=p+1)mask_pipe[c][p]<=0;
   end else begin
    lookup_valid[c]<=phase_valid[c];lookup_valid2[c]<=lookup_valid[c];
    lookup_valid3[c]<=lookup_valid2[c];lookup_valid4[c]<=lookup_valid3[c];lookup_valid5[c]<=lookup_valid4[c];lookup_valid6[c]<=lookup_valid5[c];
    compensation_valid[c]<=lookup_valid6[c];compensation_valid2[c]<=compensation_valid[c];
    compensation_valid3[c]<=compensation_valid2[c];corrected_valid[c]<=compensation_valid3[c];
    previous_mask[c]<=current_mask;
    align_mask[c]<={current_mask,previous_mask[c]}<<(active_fine[c][3:2]*4);
    shifted_mask[c]<=fine_mask[31:16];
    mask_pipe[c][0]<=shifted_mask[c];for(integer p=1;p<10;p=p+1)mask_pipe[c][p]<=mask_pipe[c][p-1];
    if(phase_valid[c])begin
     if(phase_first[c])begin
      lut_index[c]<=active_hold[c]==1?1:0;lut_hold_count[c]<=active_hold[c]-1;
     end else if(lut_hold_count[c]<=1)begin lut_hold_count[c]<=active_hold[c];lut_index[c]<=lut_index[c]+1;end
     else lut_hold_count[c]<=lut_hold_count[c]-1;
    end
   end
  end
 end endgenerate
 // Payload no longer uses fine_mask as a wide synchronous reset. Only
 // tagged valid lanes matter; the existing DDS-aligned mask still forces
 // every inactive final DAC sample to zero before source/fanout. This does
 // not move a valid sample, a mask, or any output/marker boundary.
 generate for(genvar c=0;c<2;c=c+1)begin:g_local_alignment
  for(genvar p=0;p<32;p=p+1)begin:g_coarse
   for(genvar k=0;k<6;k=k+1)begin:g_slice
    wire [1023:0] coarse_phase={corrected_phase[c],previous_phase[c]}<<(coarse_local[c][p][k]*128);
    wire [511:0] coarse_gain={corrected_gain[c],previous_amp[c]}<<(coarse_local[c][p][k]*64);
    always @(posedge clk)begin
     if(!resetn)coarse_local[c][p][k]<=0;
     else if(state==RESTART)coarse_local[c][p][k]<=alignment_fine_seed[c][p][3:2];
     if(k<4)align_phase[c][p*32+k*8+:8]<=coarse_phase[p*32+k*8+:8];
     else align_gain[c][p*16+(k-4)*8+:8]<=coarse_gain[p*16+(k-4)*8+:8];
    end
   end
  end
  for(genvar l=0;l<16;l=l+1)begin:g_fine
   for(genvar k=0;k<6;k=k+1)begin:g_slice
    wire [1023:0] fine_phase=align_phase[c]<<(fine_local[c][l][k]*32);
    wire [511:0] fine_gain=align_gain[c]<<(fine_local[c][l][k]*16);
    always @(posedge clk)begin
     if(!resetn)fine_local[c][l][k]<=0;
     else if(state==RESTART)fine_local[c][l][k]<=alignment_fine_seed[c][32+l][1:0];
     if(k<4)shifted_phase[c][l*32+k*8+:8]<=fine_phase[512+l*32+k*8+:8];
     else shifted_gain[c][l*16+(k-4)*8+:8]<=fine_gain[256+l*16+(k-4)*8+:8];
    end
   end
  end
 end endgenerate
 generate for(genvar c=0;c<2;c=c+1)begin:g_dds_channel
  for(genvar l=0;l<16;l=l+1)begin:g_lane
   wire [31:0] iq;
   // Asynchronously assert physical reset, release locally on this clock.
   // The runtime DDS stream and waveform masks keep their original latency.
   (* KEEP="TRUE", DONT_TOUCH="TRUE", MAX_FANOUT=64 *) reg dds_resetn;
   always @(posedge clk or negedge physical_resetn)begin
    if(!physical_resetn)dds_resetn<=0;else dds_resetn<=1;
   end
   dds_sine_generator u_dds(.aclk(clk),.aclken(1'b1),.aresetn(dds_resetn),.s_axis_phase_tvalid(1'b1),
    .s_axis_phase_tdata({shifted_phase[c][l*32+:32],32'b0}),
    .m_axis_data_tvalid(dds_valid[c*16+l]),.m_axis_data_tdata(iq));
   assign dds_samples[c*256+l*16+:16]=iq[31:16];
  end
 end endgenerate
 reg signed [15:0] dac_a[0:1][0:15];reg signed [16:0] dac_b[0:1][0:15];
 (* use_dsp="yes" *) reg signed [32:0] product[0:1][0:15];
 reg signed [32:0] product_result[0:1][0:15];
 reg [511:0] output_samples;
 reg [31:0] output_index,operand_index,product_index,result_index;
 reg [15:0] operand_mask[0:1],product_mask[0:1],result_mask[0:1],output_mask[0:1];
 reg [255:0] bypass_samples0[0:1],bypass_samples1[0:1],bypass_samples2[0:1];
 reg [15:0] bypass_gain0[0:1],bypass_gain1[0:1],bypass_gain2[0:1];
 always @(posedge clk)begin
  operand_index<=index_pipe[9];product_index<=operand_index;result_index<=product_index;output_index<=result_index;
 end
 generate for(genvar c=0;c<2;c=c+1)begin:g_dac_gain
  always @(posedge clk)begin
   bypass_samples0[c]<=dds_samples[c*256+:256];bypass_samples1[c]<=bypass_samples0[c];bypass_samples2[c]<=bypass_samples1[c];
   bypass_gain1[c]<=bypass_gain0[c];bypass_gain2[c]<=bypass_gain1[c];
   for(integer l=0;l<16;l=l+1)begin
    dac_a[c][l]<=$signed(dds_samples[c*256+l*16+:16]);dac_b[c][l]<=$signed({1'b0,gain_pipe[c][9][l*16+:16]});
    product[c][l]<=dac_a[c][l]*dac_b[c][l];product_result[c][l]<=product[c][l];
    bypass_gain0[c][l]<=gain_pipe[c][9][l*16+:16]==65535;
    output_samples[c*256+l*16+:16]<=result_mask[c][l]?
      (bypass_gain2[c][l]?bypass_samples2[c][l*16+:16]:product_result[c][l][31:16]):16'd0;
   end
   if(pipeline_clear[c])begin operand_mask[c]<=0;product_mask[c]<=0;result_mask[c]<=0;output_mask[c]<=0;end
   else begin operand_mask[c]<=mask_pipe[c][9];product_mask[c]<=operand_mask[c];result_mask[c]<=product_mask[c];output_mask[c]<=result_mask[c];end
  end
 end endgenerate
 // Real waveform tags, not nonzero-data tests: CW may legitimately have a zero
 // first sample and muted profiles still have a precisely timed active window.
 wire [1:0] output_wave={|output_mask[1],|output_mask[0]};
  reg [511:0] source_data;reg [129:0] source_meta;
 reg [31:0] source_gate;
 (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg [2047:0] source_tile_data;
  (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg [31:0] source_zero;
 wire [2047:0] realtime_data;wire [7:0] realtime_valid;
 wire [129:0] sink_meta;wire step_ce,fanout_busy,word_complete,tail_complete,fanout_fault;
 reg channel_fault_q;
 always @(posedge clk)channel_fault_q<=resetn && (|channel_fault);
 reg [3:0] fault_clear_guard;
 always @(posedge clk)begin
  if(!resetn)fault_clear_guard<=4'hf;
  else fault_clear_guard<={fault_clear_guard[2:0],core_reset || core_clear};
 end
 wire fault_monitor_ready=!core_reset && !core_clear && !(|fault_clear_guard);
 always @(posedge clk)begin
  source_data<=output_samples;source_tile_data<={4{output_samples}};
   // Move the wide synchronous reset into the existing final mask stage.
   // Each zero bit is registered on the same edge as its data word.
   source_zero<={32{!resetn || core_reset || fault}};
   if(!resetn || core_reset || fault)begin source_meta<=0;source_gate<=0;end
  else begin
   source_meta<={output_index,active_profile,generation,active_operation,output_wave};
   // Sample masks travel beside exactly the same payload register. Tile0
   // DAC0 follows CH0 and DAC1 follows CH1, including fine first/last samples.
   source_gate<={output_mask[1],output_mask[0]};
  end
 end
  dac_stream_fanout #(.LOCAL_SOURCE_ZERO(1),.ALWAYS_VALID_SOURCE(1),.LOCAL_TILE_DATA(1),.LOCAL_CLEAR_TREE(1),.TILE0_TRIGGER(TILE0_TRIGGER)) u_fanout(.clk(clk),.resetn(physical_resetn),.sync_clear(!resetn || core_reset || core_clear),.source_data(source_data),.source_tile_data(source_tile_data),.source_zero(source_zero),.source_gate(source_gate),
  .source_valid(2'b11),.source_meta(source_meta),.sink_ready(legacy_quality?8'hff:sink_ready),
  .sink_data(realtime_data),.sink_valid(realtime_valid),.sink_meta(sink_meta),
  .step_ce(step_ce),.busy(fanout_busy),.word_complete(word_complete),.tail_complete(tail_complete),.fault(fanout_fault));
 assign sink_data=realtime_data;
 assign sink_valid=realtime_valid;
 assign quality_ready=legacy_quality?(running || state==WAIT_QUALITY || state==DRAIN?sink_ready:8'b0):8'hff;
 // This event is valid BEFORE the DAC acceptance edge, so the GPIO output
 // register changes on that very edge. first_new_cycle is latched there too.
 // This candidate is registered at the same edge that fanout captures its
 // sink metadata. Live pending/fault/READY qualification remains same-edge.
 (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg [1:0] first_candidate;
 // First-new ownership is still acknowledged once per START/switch. Envelope
 // outputs never re-arm publication and require no separate PRI counter.
 reg tail_empty_q;
 always @(posedge clk)begin
  if(!resetn || core_reset)begin first_candidate<=0;tail_empty_q<=0;end
  else begin
   first_candidate<={2{first_pending && (|source_meta[1:0]) && !fault && !fanout_fault}};
   tail_empty_q<=output_wave==0 && source_meta[1:0]==0 && sink_meta[1:0]==0;
  end
 end
 wire first_boundary_event=first_pending && first_candidate[0] && word_complete && !fault && !fanout_fault;
 wire first_boundary_capture_event=first_pending && first_candidate[1] && word_complete && !fault && !fanout_fault;
 // GPIO has word-clock resolution and is high when either accepted logical
 // channel contains active samples. DAC envelopes retain individual samples.
 wire output_envelope=word_complete && (|sink_meta[1:0]) && !fault && !fanout_fault;
 assign debug_trace={event_accept_pulse,output_envelope,last_pulse,fault,published,mode[1:0],cycles,timing_owner,first_owner,active_profile,hardware_status[24:0]};
 task automatic emit_reply(input [31:0] code);
  begin
   reply<=0;reply[0*32+:32]<=mode;reply[1*32+:32]<=compensation;
   reply[2*32+:32]<=active_profile;reply[3*32+:32]<=published?generation:0;
   reply[4*32+:32]<=running;reply[5*32+:32]<=base_fault || fault;
   reply[6*32+:32]<=legacy_quality?correction_fault:0;
   reply[7*32+:32]<=active_operation;reply[8*32+:32]<=hardware_status;
   reply[9*32+:64]<=accept_cycle;reply[11*32+:64]<=last_old_cycle;reply[13*32+:64]<=first_new_cycle;
   reply[15*32+:32]<=timing_owner;reply[16*32+:32]<=first_owner;
   reply[17*32+:32]<=sealed;reply[18*32+:32]<=safe_idle;
   reply[19*32+:32]<=armed;reply[20*32+:32]<=active_id[1];
   reply[21*32+:32]<=active_enable[0]?active_fine[0]:32'hffffffff;
   reply[22*32+:32]<=active_enable[1]?active_fine[1]:32'hffffffff;
   reply[23*32+:32]<=active_enable[0]?((active_fine[0]+active_tail[0]+15)&15):32'hffffffff;
   reply[24*32+:32]<=active_enable[1]?((active_fine[1]+active_tail[1]+15)&15):32'hffffffff;
   reply[25*32+:64]<=trigger_cycle;reply[27*32+:32]<=trigger_accepted;reply[28*32+:32]<=trigger_rejected;
   reply[29*32+:64]<=generation_cycle;reply[31*32+:32]<=code;
   reply[32*32+:32]<=schema;reply[33*32+:32]<=32'hffffffff;
   reply[34*32+:32]<=32'd0;reply[35*32+:32]<=generation;reply[36*32+:64]<=cycles;
   reply[38*32+:32]<=32'd0;reply[39*32+:32]<=32'd0;
   reply[40*32+:32]<=32'h43575132;reply[53*32+:32]<=256;reply[54*32+:32]<=256;reply[55*32+:32]<=7;
   if(cw_mode)begin
    reply[4*32+:32]<=cw_running;reply[17*32+:32]<=cw_sealed;reply[19*32+:32]<=cw_ready && cw_running && !cw_await_output_status;
    reply[25*32+:64]<=cw_trigger_cycle;reply[27*32+:32]<=cw_accepted;reply[28*32+:32]<=cw_rejected;
    reply[40*32+:32]<=32'h43575132;reply[41*32+:32]<=cw_has_current && !cw_random?{24'b0,cw_code}:32'hffffffff;reply[42*32+:32]<=cw_has_current?{24'b0,cw_point}:32'hffffffff;
    reply[43*32+:32]<=cw_ready && !cw_await_output_status;reply[44*32+:32]<=cw_event;
    reply[46*32+:32]<=cw_random;reply[47*32+:32]<=cw_point_count;reply[48*32+:32]<=cw_sequence_length;
    reply[49*32+:32]<=cw_seed;reply[50*32+:32]<=cw_running && !cw_has_current;
    reply[51*32+:32]<=cw_has_current;reply[52*32+:32]<=cw_rng;
    reply[53*32+:32]<=256;reply[54*32+:32]<=256;reply[55*32+:32]<=7;
   end
   cmd_done<=1;
  end
 endtask
 // Read mutations on the following clock, after their nonblocking writes.
 // An external edge has no host command to acknowledge.
 task automatic snapshot(input [31:0] code);
  begin ack_code<=code;state<=ACK_REPLY;end
 endtask
 always @(posedge clk)begin
  if(!resetn)begin
   state<=IDLE;cmd<=0;cmd_done<=0;reply<=0;generation<=0;mode<=0;compensation<=0;schema<=2;
   quality_mode_local<=1;rf_event_count<=0;rf_uploaded<=0;
   cmd_id_match<=0;cmd0_match<=0;cmd1_match<=0;
   lookup0<=0;lookup1<=0;lookup_slot<=0;
   lookup0_valid<=0;lookup1_valid<=0;lookup_slot_valid<=0;lookup_pair_valid<=0;
   entry_safe_idle<=0;entry_sealed<=0;entry_generation<=0;
   entry_static_valid<=0;cold_code<=0;
   verify_actual<=0;verify_expected<=0;verify_mismatch<=0;verify_lut<=0;verify_lut_last<=0;lut_expected<=0;lut_write_address<=0;lut_write_data<=0;lut_write_channel<=0;
   prepared_start_zero<=0;active_start_zero<=0;start_copies[0]<=0;start_copies[1]<=0;
   active_slot<=0;target_slot<=0;present<=0;slots_present<=0;
   sealed<=0;running<=0;published<=0;legacy_quality<=0;fault<=0;armed<=0;ack_code<=0;channel_fired<=0;
   active_profile<=0;active_operation<=0;
   prepared_enable<=0;active_enable<=0;prepared_period<=0;prepared_period_last<=0;active_period_last<=0;execution_ready<=0;
   for(integer c=0;c<2;c=c+1)begin
    prepared_bank[c]<=0;active_bank[c]<=0;prepared_id[c]<=0;active_id[c]<=0;
    prepared_start[c]<=0;active_start[c]<=0;prepared_words[c]<=0;active_words[c]<=0;
    prepared_start_previous[c]<=0;active_start_previous[c]<=0;
    prepared_last_word[c]<=0;active_last_word[c]<=0;prepared_hold[c]<=0;active_hold[c]<=0;
    prepared_segments[c]<=0;active_segments[c]<=0;prepared_fine[c]<=0;active_fine[c]<=0;
    prepared_tail[c]<=0;active_tail[c]<=0;prepared_first_mask[c]<=0;active_first_mask[c]<=0;
    prepared_tail_mask[c]<=0;active_tail_mask[c]<=0;
   end
   frame_word<=0;requested_operation<=0;requested_profile<=0;trigger_accepted<=0;trigger_rejected<=0;
   cycles<=0;accept_cycle<=0;last_old_cycle<=0;last_current_cycle<=0;first_new_cycle<=0;trigger_cycle<=0;generation_cycle<=0;
   timing_owner<=0;first_owner<=0;hardware_status<=0;first_pending<=0;
   event_accept_pulse<=0;first_pulse<=0;last_pulse<=0;core_reset<=0;core_stop<=0;core_clear<=0;
   drain_left<=0;watchdog<=0;lut_copy_index<=0;warm_ch<=0;cold_wr<=0;meta_wr<=0;verify_rd<=0;
   prepare_heads<=0;commit_heads<=0;prepare_seen<=0;
   cold_addr<=0;cold_lane<=0;cold_data<=0;meta_data<=0;compact_wr<=0;compact_verify<=0;compact_data<=0;trigger_sync<=0;previous_trigger<=0;
   for(integer i=0;i<2;i=i+1)begin ids[i]<=0;lengths[i]<=0;holds[i]<=1;lut_lengths[i]<=0;segment_counts[i]<=0;end
   for(integer i=0;i<1;i=i+1)begin b0[i]<=0;b1[i]<=0;starts0[i]<=0;starts1[i]<=0;durations[i]<=0;
    enables[i]<=0;fine0[i]<=0;fine1[i]<=0;tail0[i]<=16;tail1[i]<=16;end
  end else begin
   cycles<=cycles+1;cmd_done<=0;cold_wr<=0;meta_wr<=0;verify_rd<=0;compact_wr<=0;compact_verify<=0;
   if(fault)begin sealed<=0;execution_ready<=0;end
   prepare_heads<=0;commit_heads<=0;
   core_reset<=0;core_stop<=0;core_clear<=0;event_accept_pulse<=0;first_pulse<=0;last_pulse<=0;
   trigger_sync<={trigger_sync[1:0],trigger_in};previous_trigger<=trigger_sync[2];
   for(integer c=0;c<2;c=c+1)begin
    if(runtime_enable && frame_word==active_period_last)begin
     start_copies[c]<={32{active_enable[c] && active_start_zero[c]}};
     
    end else begin
     start_copies[c]<={32{runtime_enable && !channel_fired[c] && active_enable[c] && frame_word==active_start_previous[c]}};
     
    end
   end
   if(running && !legacy_quality)begin
    if(frame_word==active_period_last)begin
     frame_word<=0;channel_fired<=0;
    end else frame_word<=frame_word+1;
   end
   if(channel_start[0])channel_fired[0]<=1;
   if(channel_start[1])channel_fired[1]<=1;
   if(running && !legacy_quality && frame_word==active_period_last)channel_fired<=0;
   if(word_complete && sink_meta[1:0]!=0 && !legacy_quality)begin
    last_current_cycle<=cycles;last_pulse<=1;
    if(state==DRAIN)last_old_cycle<=cycles;
    if(first_boundary_capture_event)begin
     first_pending<=0;first_new_cycle<=cycles;first_owner<=active_operation;
     generation_cycle<=cycles;first_pulse<=1;published<=1;
    end
   end
   if(cw_mode)begin
    running<=cw_running;sealed<=cw_sealed;armed<=cw_ready && cw_running && !cw_await_output_status;
    if(cw_first)begin
     first_pending<=1;published<=0;accept_cycle<=cw_trigger_cycle;timing_owner<=cw_event;
     active_operation<=cw_event;active_profile<={24'b0,cw_point}+1;
     active_id[0]<=cw_path?32'hffffffff:{24'b0,cw_point}+1;
     active_id[1]<=cw_path?{24'b0,cw_point}+1:32'hffffffff;
     active_enable<=cw_path?2'b10:2'b01;active_fine[0]<=0;active_fine[1]<=0;
     active_tail_mask[0]<=16'hffff;active_tail_mask[1]<=16'hffff;
     active_last_word[0]<=32'hffffffff;active_last_word[1]<=32'hffffffff;active_hold[0]<=1;active_hold[1]<=1;
    end
   end
   case(state)
    CW_REPLY:begin
     if(cw_done)begin
      if(cmd[31:0]==32 && cw_status==0)begin
       mode<=3;compensation<=0;quality_mode_local<=0;schema<=3;rf_event_count<=0;rf_uploaded<=0;
       core_stop<=0;core_reset<=1;fault<=0;hardware_status<=0;generation<=generation+1;
       first_owner<=0;timing_owner<=0;first_pending<=0;published<=0;
      end
      ack_code<=cw_status;state<=ACK_REPLY;
     end
    end
    IDLE:if(cmd_valid)begin
     cmd<=command;watchdog<=0;
     if(cw_request)begin
      if(!cw_command)snapshot(20);else begin
      state<=CW_REPLY;
      end
     end else if(command[31:0]==8 || command[31:0]==14 || command[31:0]==15)snapshot(3);
     else if(command[31:0]==7 || command[31:0]==12)begin
      for(integer i=0;i<2;i=i+1)begin
       // Slot identity lookup historically did not require present[i]. Keep
       // that exact rule; binding profile-pair lookup does require it.
       cmd_id_match[i]<=ids[i]==command[2*32+:32];
       cmd0_match[i]<=present[i] && ids[i]==command[3*32+:32];
       cmd1_match[i]<=present[i] && ids[i]==command[4*32+:32];
      end
      entry_safe_idle<=safe_idle;entry_sealed<=sealed;
      entry_generation<=command[31:0]==7 ? command[3*32+:32]==generation : command[5*32+:32]==generation;
      entry_static_valid<=command[31:0]==12 ?
       (command[1*32+:32]==0 && command[2*32+:32]!=0 &&
        command[7*32+:32]>=1 && command[7*32+:32]<=3 &&
        (command[8*32+:32]&32'he0e0f0f0)==0 &&
        command[8*32+16+:5]>=1 && command[8*32+16+:5]<=16 &&
        command[8*32+24+:5]>=1 && command[8*32+24+:5]<=16) :
       (command[3*32+:32]==1 && command[4*32+:32]!=0);
      state<=CMD_LOOKUP;
     end else begin
     case(command[31:0])
      1:begin running<=0;armed<=0;execution_ready<=0;core_stop<=1;requested_operation<=0;start_copies[0]<=0;start_copies[1]<=0;drain_left<=DRAIN_CYCLES;state<=DRAIN;end
      2:if(!safe_idle)snapshot(20);
       else if(command[2*32+:32]>1 || command[6*32+:32]>256)snapshot(3);
       else if(command[2*32+:32]==0 && command[4*32+:32]==2)snapshot(3);
       else begin
       generation<=command[1*32+:32];mode<=command[2*32+:32];compensation<=command[3*32+:32];schema<=command[4*32+:32];
       quality_mode_local<=command[2*32+:32]==0;
        rf_event_count<=command[5*32+5] ? command[6*32+:9] : 9'd0;
        rf_uploaded<=0;
       start_copies[0]<=0;start_copies[1]<=0;
       legacy_quality<=0;
       present<=0;slots_present<=0;sealed<=0;published<=0;armed<=0;fault<=0;execution_ready<=0;
       timing_owner<=0;first_owner<=0;first_pending<=0;first_pulse<=0;hardware_status<=0;core_reset<=1;snapshot(0);
      end
      3:if(!safe_idle || command[1*32+:32]>1 ||
            command[5*32+:32]>2048)snapshot(20);else begin
       ids[command[1*32+:3]]<=command[2*32+:32];lengths[command[1*32+:3]]<=command[3*32+:32];
       segment_counts[command[1*32+:3]]<=command[5*32+:12];lut_lengths[command[1*32+:3]]<=command[7*32+:32];
       holds[command[1*32+:3]]<=command[8*32+:32]==0?1:command[8*32+:32];
       present[command[1*32+:3]]<=1;snapshot(0);
      end
      6:if(!safe_idle || command[1*32+:32]!=generation || rf_uploaded!=rf_event_count)snapshot(43);else begin
       sealed<=1;
       // Legacy firmware fallback. New HAL binds every schema's groups.
       if(schema==2 && slots_present==0)begin
        b0[0]<=0;b1[0]<=1;durations[0]<=command[6*32+:32];starts0[0]<=command[9*32+:32];starts1[0]<=command[10*32+:32];
        enables[0]<=command[11*32+:2];fine0[0]<=0;fine1[0]<=0;tail0[0]<=16;tail1[0]<=16;slots_present[0]<=1;active_slot<=0;
       end
       snapshot(0);
      end
      9:snapshot(0);
      10:if(!safe_idle)snapshot(20);else begin fault<=0;hardware_status<=0;core_clear<=1;snapshot(0);end
      16:if(!safe_idle || command[32+17+:5]==0 || command[32+17+:5]>29 ||
               {1'b0,command[32+:16]}+command[32+17+:5]>65536)snapshot(40);
       else begin lut_copy_index<=0;state<=LUT_WRITE;end
      17:if(!safe_idle || sealed || command[2*32+:32]>15 || command[1*32+:9]>=3 ||
             command[1*32+10+:2]!=0 || command[1*32+12+:20]!=0)snapshot(20);
       else begin
        // Global alternating profile index maps to one of four local banks.
        warm_ch<=command[1*32+9];cold_addr<={3'b000,command[1*32+12+:2],command[1*32+:9]};
        cold_lane<=command[2*32+:4];cold_data<=command[3*32+:384];meta_data<=command[15*32+:160];state<=WARM_WRITE;
       end
      26:if(!safe_idle || sealed || rf_uploaded>=rf_event_count ||
             command[1*32+:32]!={23'b0,rf_uploaded} || command[2*32+:32]>=200000 ||
             command[3*32+16+:16]!=0)snapshot(40);else begin
        rf_events[rf_uploaded[7:0]]<={command[2*32+:18],command[3*32+:16]};
        rf_uploaded<=rf_uploaded+1'b1;snapshot(0);
      end
      25:if(!safe_idle || sealed || command[1*32+10+:2]!=0 || command[1*32+14+:18]!=0 ||
             command[2*32+:32]==0)snapshot(20);
       else begin
        warm_ch<=command[1*32+9];cold_addr<={3'b000,command[1*32+12+:2],command[1*32+:9]};
        compact_data<={command[2*32+:32],command[3*32+:512]};state<=COMPACT_WRITE;
       end
      default:snapshot(3);
     endcase
     end
    end
    CMD_LOOKUP:begin
     lookup0<=matched0;lookup1<=matched1;lookup_slot<=matched_slot;
     lookup0_valid<=matched0_valid;lookup1_valid<=matched1_valid;lookup_slot_valid<=matched_slot_valid;
     state<=CMD_READ;
    end
    CMD_READ:begin
     // Widen before adding so profile7 cannot wrap to profile0.
     lookup_pair_valid<=lookup0_valid && lookup1_valid && !lookup0[0] &&
       {1'b0,lookup1}==({1'b0,lookup0}+4'd1);
     lookup_geometry_valid<=
       (!cmd[7*32] || channel_fits(cmd[5*32+:32],lengths[lookup0],cmd[2*32+:32],cmd[8*32+:4],cmd[8*32+16+:5])) &&
       (!cmd[7*32+1] || channel_fits(cmd[6*32+:32],lengths[lookup1],cmd[2*32+:32],cmd[8*32+8+:4],cmd[8*32+24+:5]));
     state<=CMD_CHECK;
    end
    CMD_CHECK:begin
     case(cmd[31:0])
      12:cold_code<=entry_safe_idle && entry_static_valid && lookup_pair_valid && lookup_geometry_valid ? 0 : 35;
      7:cold_code<=entry_sealed && entry_safe_idle && entry_generation && lookup_slot_valid ? 0 : 43;
      default:cold_code<=3;
     endcase
     state<=CMD_COMMIT;
    end
    CMD_COMMIT:if(fault)snapshot(54);
     else if(cold_code!=0)snapshot(cold_code);
     else begin
      case(cmd[31:0])
       12:begin
        b0[cmd[1*32+:2]]<=lookup0;b1[cmd[1*32+:2]]<=lookup1;
        durations[cmd[1*32+:2]]<=cmd[2*32+:32];starts0[cmd[1*32+:2]]<=cmd[5*32+:32];starts1[cmd[1*32+:2]]<=cmd[6*32+:32];
        enables[cmd[1*32+:2]]<=cmd[7*32+:2];
        fine0[cmd[1*32+:2]]<=cmd[8*32+:4];fine1[cmd[1*32+:2]]<=cmd[8*32+8+:4];
        tail0[cmd[1*32+:2]]<=cmd[8*32+16+:5];tail1[cmd[1*32+:2]]<=cmd[8*32+24+:5];
        slots_present[cmd[1*32+:2]]<=1;snapshot(0);
       end
       7:begin
        requested_operation<=cmd[1*32+:32];requested_profile<=cmd[2*32+:32];target_slot<=lookup_slot;
        // Software-command acceptance is this actual decision edge. Do not
        // backdate it to the receipt edge. Physical-trigger timing is unchanged.
        accept_cycle<=cycles;timing_owner<=cmd[1*32+:32];event_accept_pulse<=1;
        if(legacy_quality)begin running<=1;active_profile<=cmd[2*32+:32];active_operation<=cmd[1*32+:32];state<=WAIT_QUALITY;end
        else begin armed<=0;state<=PREPARE_REQUEST;end
       end
       default:snapshot(3);
      endcase
     end
    // Preparation is cold START work. RESTART commits the prepared channel pair
    // only after both heads are ready; subsequent PRI starts use the active cache.
    PREPARE_REQUEST:begin
     execution_ready<=0;prepared_enable<=enables[target_slot];prepared_period<=durations[target_slot];
     prepared_bank[0]<=b0[target_slot];prepared_bank[1]<=b1[target_slot];
     prepared_start[0]<=starts0[target_slot];prepared_start[1]<=starts1[target_slot];
     prepared_fine[0]<=fine0[target_slot];prepared_fine[1]<=fine1[target_slot];
     prepared_tail[0]<=tail0[target_slot];prepared_tail[1]<=tail1[target_slot];
     state<=PREPARE_LOAD;
    end
    PREPARE_LOAD:begin
     // Explicit channel reads keep the cold bank selectors independent.
     prepared_id[0]<=ids[prepared_bank[0]];prepared_words[0]<=lengths[prepared_bank[0]];
     prepared_hold[0]<=holds[prepared_bank[0]];
     prepared_segments[0]<=segment_counts[prepared_bank[0]]==0?12'd1:segment_counts[prepared_bank[0]];
     prepared_first_mask[0]<=16'hffff<<prepared_fine[0];
     prepared_tail_mask[0]<=16'hffff>>(16-prepared_tail[0]);
     prepared_id[1]<=ids[prepared_bank[1]];prepared_words[1]<=lengths[prepared_bank[1]];
     prepared_hold[1]<=holds[prepared_bank[1]];
     prepared_segments[1]<=segment_counts[prepared_bank[1]]==0?12'd1:segment_counts[prepared_bank[1]];
     prepared_first_mask[1]<=16'hffff<<prepared_fine[1];
     prepared_tail_mask[1]<=16'hffff>>(16-prepared_tail[1]);
     prepared_period_last<=prepared_period-1;state<=PREPARE_CALC;
    end
    PREPARE_CALC:begin
     for(integer c=0;c<2;c=c+1)begin
      prepared_last_word[c]<=prepared_words[c]-1;
      prepared_start_previous[c]<=prepared_start[c]-1;
      prepared_start_zero[c]<=prepared_start[c]==0;
     end
     state<=PREPARE_HEADS;
    end
    PREPARE_HEADS:begin prepare_heads<=1;prepare_seen<=~prepared_enable;state<=PREPARE_WAIT;end
    PREPARE_WAIT:begin
     prepare_seen<=prepare_seen|prepare_done;
     if(fault || base_fault || |channel_fault)begin
      fault<=1;hardware_status<=54;first_owner<=0;first_pending<=0;first_pulse<=0;snapshot(54);
     end else if(&(prepare_seen|prepare_done) && &(prepared_valid | ~prepared_enable))begin
      execution_ready<=1;state<=RESTART;
     end
    end
    WARM_WRITE:begin cold_wr<=1;if(cold_lane==15)meta_wr<=1;state<=WARM_READ;end
    WARM_READ:begin verify_rd<=1;state<=WARM_VERIFY;end
    WARM_VERIFY:if(verify_valid[warm_ch])begin
     verify_actual<={cold_lane==15 ? verify_meta[warm_ch*160+:160] : 160'd0,verify_data[warm_ch*384+:384]};
     verify_expected<={cold_lane==15 ? meta_data : 160'd0,cold_data};
     verify_lut<=0;state<=VERIFY_COMPARE;
    end
    COMPACT_WRITE:begin compact_wr<=1;state<=COMPACT_READ;end
    COMPACT_READ:begin compact_verify<=1;state<=COMPACT_VERIFY;end
    COMPACT_VERIFY:if(compact_verify_valid[warm_ch])begin
     verify_actual<=compact_verify_data[warm_ch*544+:544];verify_expected<=compact_data;
     verify_lut<=0;state<=VERIFY_COMPARE;
    end
    LUT_WRITE:begin
     // Remove command payload selection and address addition from physical
     // BRAM ports. This record remains stable through write and readback.
     lut_write_address<=cmd[32+:16]+lut_copy_index;
     lut_write_data<=cmd[(2+lut_copy_index)*32+:32];lut_write_channel<=cmd[32+16];
     state<=LUT_WRITE_LOCAL;
    end
    LUT_WRITE_LOCAL:state<=LUT_WRITE_DISPATCH;
    LUT_WRITE_DISPATCH:state<=LUT_READ;
    LUT_READ:begin
     // The actual write occurs now from the previous local request. The
     // read is locally registered now and reaches BRAM one edge later.
     lut_expected<=lut_write_data;state<=LUT_VERIFY;
    end
    LUT_VERIFY:if(lut_result_valid[lut_write_channel])begin
     verify_actual<={512'd0,lut_q[lut_write_channel]};verify_expected<={512'd0,lut_expected};
     verify_lut<=1;verify_lut_last<=({1'b0,lut_copy_index}+7'd1)==cmd[32+17+:5];
     state<=VERIFY_COMPARE;
    end
    VERIFY_COMPARE:begin
     for(integer word=0;word<17;word=word+1)
      verify_mismatch[word]<=verify_actual[word*32+:32]!=verify_expected[word*32+:32];
     state<=VERIFY_DECIDE;
    end
    VERIFY_DECIDE:if(|verify_mismatch)begin
     fault<=1;first_owner<=0;first_pending<=0;first_pulse<=0;hardware_status<=54;snapshot(54);
    end else if(verify_lut && !verify_lut_last)begin lut_copy_index<=lut_copy_index+1;state<=LUT_WRITE;end
    else snapshot(0);
    DRAIN:if(drain_left!=0)drain_left<=drain_left-1;
     else if((!legacy_quality || quality_safe_idle) && tail_empty_q)begin
      if(cmd[31:0]==1)begin published<=0;hardware_status<=0;snapshot(0);end
      else state<=RESTART;
     end
    RESTART:begin
     commit_heads<=1;
     active_enable<=prepared_enable;active_period_last<=prepared_period_last;
     active_start_zero<=prepared_start_zero;
     for(integer c=0;c<2;c=c+1)begin
      active_bank[c]<=prepared_bank[c];active_id[c]<=prepared_id[c];active_start[c]<=prepared_start[c];
      active_start_previous[c]<=prepared_start_previous[c];
      start_copies[c]<={32{prepared_enable[c] && prepared_start_zero[c]}};
      active_words[c]<=prepared_words[c];active_last_word[c]<=prepared_last_word[c];active_hold[c]<=prepared_hold[c];
      active_segments[c]<=prepared_segments[c];active_fine[c]<=prepared_fine[c];active_tail[c]<=prepared_tail[c];
      active_first_mask[c]<=prepared_first_mask[c];active_tail_mask[c]<=prepared_tail_mask[c];
     end
     active_slot<=target_slot;active_operation<=requested_operation;active_profile<=requested_profile;
     frame_word<=0;channel_fired<=0;running<=1;published<=0;first_pending<=1;first_owner<=0;state<=WAIT_FIRST;
    end
    WAIT_FIRST:if(fault || base_fault)snapshot(54);else if(published && !first_pending)snapshot(0);
    WAIT_QUALITY:if(quality_running && |(quality_valid & sink_ready))begin
     published<=1;first_new_cycle<=cycles;first_owner<=active_operation;generation_cycle<=cycles;first_pulse<=1;snapshot(0);
    end
    ACK_REPLY:begin emit_reply(ack_code);state<=IDLE;end
    default:snapshot(23);
   endcase
   if(state!=IDLE)begin
    watchdog<=watchdog+1;
    if(watchdog==24'd3999999)begin running<=0;core_stop<=1;start_copies[0]<=0;start_copies[1]<=0;hardware_status<=21;fault<=1;first_owner<=0;first_pending<=0;first_pulse<=0;snapshot(21);end
   end
   // Fault wins over transition state updates on the same edge.
   if(!fault && fault_monitor_ready && ((running && channel_fault_q) || (cw_mode && cw_fault) || fanout_fault))begin
    fault<=1;sealed<=0;execution_ready<=0;first_owner<=0;first_pending<=0;first_pulse<=0;
    hardware_status<=54;running<=0;armed<=0;core_stop<=1;
    start_copies[0]<=0;start_copies[1]<=0;
    if(state!=IDLE)snapshot(54);
   end
  end
 end
endmodule
`default_nettype wire

`timescale 1ns/1ps
`default_nettype none
// One channel's 65536 x 32 QUALITY correction table.
// Request -> bank-local request -> BRAM read -> BRAM output register ->
// four-bank group selection register -> final selection register -> engine lut_local.
// rd_valid/rd_data are available after five edges; the consumer captures on
// the sixth. No address or waveform phase is advanced to conceal the delay.
module channel_correction_memory #(parameter integer LOCAL_COLD_COPIES=0) (
 input wire clk,clear,
 input wire wr_enable,input wire [15:0] wr_address,input wire [31:0] wr_data,
 input wire rd_enable,input wire [15:0] rd_address,
 input wire [15:0] runtime_enable_local,cold_read_local,input wire [15:0] cold_address,
 output reg [31:0] rd_data,output wire rd_valid
);
 wire [31:0] bank_data[0:15];
 reg [3:0] select_bank0,select_bank1;
 (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg [1:0] select_bank2_low[0:3];
 reg [1:0] select_bank2_high;
 (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg [11:0] write_address_group[0:3];
 (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg [31:0] write_data_group[0:3];
 wire [15:0] applied_cold=LOCAL_COLD_COPIES?cold_read_local:16'd0;
 wire [15:0] applied_runtime=LOCAL_COLD_COPIES?runtime_enable_local:16'hffff;
 wire effective_read=applied_cold[0] || (rd_enable && applied_runtime[0]);
 reg [1:0] select_group;
 reg [4:0] valid_pipe;
 (* KEEP="TRUE" *) reg [31:0] group_data[0:3];
 always @(posedge clk)begin
  select_bank0<=applied_cold[0]?cold_address[15:12]:rd_address[15:12];
  select_bank1<=select_bank0;select_bank2_high<=select_bank1[3:2];
  select_group<=select_bank2_high;
  for(integer g=0;g<4;g=g+1)begin
   select_bank2_low[g]<=select_bank1[1:0];
   write_address_group[g]<=wr_address[11:0];write_data_group[g]<=wr_data;
  end
  rd_data<=group_data[select_group];
  if(clear)valid_pipe<=0;
  else valid_pipe<={valid_pipe[3:0],effective_read};
 end
 generate for(genvar b=0;b<16;b=b+1)begin:g_bank
  localparam [3:0] BANK_INDEX=b;
  // Preserve these local copies: each address/enable drives only four BRAMs.
  // Data are unconditional; only narrow enables need a reset.
  (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg [11:0] read_address,write_address;
  (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg [31:0] write_data;
  (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg read_enable,write_enable;
  always @(posedge clk)begin
   read_address<=applied_cold[b]?cold_address[11:0]:rd_address[11:0];
   write_address<=LOCAL_COLD_COPIES?write_address_group[b/4]:wr_address[11:0];
   write_data<=LOCAL_COLD_COPIES?write_data_group[b/4]:wr_data;
   if(clear)begin read_enable<=0;write_enable<=0;end
   else begin
    read_enable<=(applied_cold[b] && cold_address[15:12]==BANK_INDEX) ||
      (rd_enable && applied_runtime[b] && rd_address[15:12]==BANK_INDEX);
    write_enable<=wr_enable && wr_address[15:12]==BANK_INDEX;
   end
  end
  xpm_memory_sdpram #(
   .MEMORY_SIZE(4096*32),.MEMORY_PRIMITIVE("block"),
   .CLOCKING_MODE("common_clock"),.ECC_MODE("no_ecc"),
   .MEMORY_INIT_FILE("none"),.MEMORY_INIT_PARAM("0"),.USE_MEM_INIT(0),
   .AUTO_SLEEP_TIME(0),.WAKEUP_TIME("disable_sleep"),
   .MEMORY_OPTIMIZATION("true"),.CASCADE_HEIGHT(1),.RAM_DECOMP("auto"),
   .WRITE_DATA_WIDTH_A(32),.BYTE_WRITE_WIDTH_A(32),.ADDR_WIDTH_A(12),
   .READ_DATA_WIDTH_B(32),.ADDR_WIDTH_B(12),.READ_LATENCY_B(2),
   .READ_RESET_VALUE_B("0"),.WRITE_MODE_B("read_first"),.RST_MODE_B("SYNC"),
   .SIM_ASSERT_CHK(1),.MESSAGE_CONTROL(0)
  ) u_ram (
   .clka(clk),.ena(write_enable),.wea(write_enable),.addra(write_address),.dina(write_data),
   .clkb(clk),.rstb(1'b0),.enb(read_enable),.regceb(1'b1),.addrb(read_address),.doutb(bank_data[b]),
   .sleep(1'b0),.injectsbiterra(1'b0),.injectdbiterra(1'b0),.sbiterrb(),.dbiterrb()
  );
 end
 for(genvar g=0;g<4;g=g+1)begin:g_read_group
  always @(posedge clk)begin
   case(select_bank2_low[g])
    2'd0:group_data[g]<=bank_data[4*g];
    2'd1:group_data[g]<=bank_data[4*g+1];
    2'd2:group_data[g]<=bank_data[4*g+2];
    default:group_data[g]<=bank_data[4*g+3];
   endcase
  end
 end endgenerate
 assign rd_valid=valid_pipe[4];
endmodule
`default_nettype wire

