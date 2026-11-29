`timescale 1ns/1ps
`default_nettype none
// The production engine uses one profile with up to 2048 descriptors per channel.
// Up to three segment heads are prepared before START. A registered serial
// expander prepares later segments into four small buffers while output runs.
// Phase is modulo 2^60. QUALITY retains cubic amplitude for existing stitching;
// demonstration profiles carry constant amplitude, checked by the cold host.
module parallel_phase_generator #(
    parameter integer PROFILE_COUNT = 3,
    parameter integer LOCAL_START_COPIES = 0,
    parameter integer LOCAL_PAYLOAD_COPIES = 0,
    parameter integer EARLY_COMMIT = 0
) (
    input wire wave_clk, resetn, ce, agile_layout, quality_mode,
    input wire cold_wr, input wire [13:0] cold_addr,
    input wire [3:0] cold_lane, input wire [383:0] cold_data,
    input wire meta_wr, input wire [13:0] meta_addr,
    input wire [159:0] meta_data,
    input wire verify_rd, input wire [13:0] verify_addr,
    input wire [3:0] verify_lane,
    output reg [383:0] verify_data, output reg [159:0] verify_meta,
    output reg verify_valid,
    input wire compact_wr, input wire [13:0] compact_addr,
    input wire [543:0] compact_data,
    input wire compact_verify, input wire [13:0] compact_verify_addr,
    output reg [543:0] compact_verify_data,
    output reg compact_verify_valid,
    input wire prepare, input wire [2:0] prepare_profile,
    output reg prepare_done, prepared_valid,
    input wire commit_prepared, input wire commit_early,
    input wire start, input wire [31:0] start_copies,
    input wire [287:0] payload_start_copies,
    input wire [2:0] profile_index,
    input wire [11:0] segment_count, input wire [31:0] total_words,
    input wire stop, clear_fault,
    output wire [7:0] profile_ready,
    output reg active, output reg [511:0] phase_word,
    output reg [255:0] amplitude_word,
    output reg out_valid, out_first, out_last,
    output reg [31:0] word_index, output reg underflow, fault
);
    localparam integer CACHE_DEPTH = PROFILE_COUNT * 3;
    // Independent modes prepare only while stopped; one profile needs one bank.
    localparam integer HOT_BUFFERS = PROFILE_COUNT == 1 ? 1 : 2;
    localparam signed [64:0] AMP_ONE = 65'sd1152921504606846976;
    localparam signed [64:0] AMP_HALF_LSB = 65'sd8796093022208;
    localparam PF_IDLE=0, PF_READ=1, PF_CAPTURE=2, PF_PARTS=3,
               PF_SUMS=4, PF_INIT=5, PF_LANES=6;

    function automatic address_ok(input [13:0] a);
        begin address_ok = agile_layout ?
            (a[13:11] < PROFILE_COUNT && a[10:0] < 32) :
            (a[13:11] == 0); end
    endfunction
    function automatic [10:0] pool_address(input [13:0] a);
        begin pool_address = agile_layout ? {4'b0000,a[12:11],a[4:0]} : a[10:0]; end
    endfunction
    function automatic head_address_ok(input [13:0] a);
        begin head_address_ok = address_ok(a) && a[10:0] < 3; end
    endfunction
    function automatic [31:0] rounded_phase(input [59:0] x);
        reg [59:0] rounded;
        begin rounded=x+60'h000000008000000; rounded_phase=rounded[59:28]; end
    endfunction
    function automatic [15:0] rounded_amplitude(input signed [63:0] x);
        reg [16:0] rounded;
        begin
            // Exact Q60 -> unsigned16 round/saturate. Adding 2^43 cannot
            // propagate any discarded bit[42:0] into retained bit44.
            rounded={1'b0,x[59:44]}+{16'b0,x[43]};
            if(x[63])rounded_amplitude=0;
            else if((|x[62:60]) || rounded[16])rounded_amplitude=16'hffff;
            else rounded_amplitude=rounded[15:0];
        end
    endfunction

    // The memory and its synchronous read register share a hierarchy. There is
    // exactly one syntactic read, including cold readback and online prefetch.
    (* ram_style="block" *) reg [543:0] descriptors [0:2047];
    reg [543:0] descriptor_q;
    reg [2047:0] descriptor_written;
    reg [2:0] pf_state;
    reg [11:0] issue_segment, pf_segment;
    reg [1:0] pf_slot;
    reg [3:0] pf_lane;
    reg read_verify_pending;
    reg [2:0] run_profile;
    reg [11:0] run_segments, current_segment;
    reg [31:0] words_left, segment_left, current_word;
    // Track terminal predicates on the same edges that update their counters.
    // START admission still sees the current word, without a wide comparison
    // or segment increment feeding its high-fanout enable tree.
    reg word_tail, segment_tail, last_segment;
    // Phase and QUALITY envelope have independent execution state. Static
    // profiles never populate or advance the envelope column.
    reg [191:0] current_phase [0:15];
    reg [191:0] current_amplitude [0:15];
    reg [191:0] queued_phase [0:15][0:3];
    reg [191:0] queued_amplitude [0:15][0:3];
    reg [63:0] static_amplitude [0:PROFILE_COUNT-1];
    reg [15:0] static_gain [0:PROFILE_COUNT-1];
    reg [PROFILE_COUNT-1:0] static_written;
    reg run_quality;
    reg [15:0] run_gain;
    reg [159:0] queued_meta [0:3];
    reg [3:0] queue_valid;
    reg [11:0] queue_segment [0:3];

    // One cold BRAM read port serves readback and the stopped/ARM preparer.
    // Runtime only reads the active FF buffer; preparing the next profile
    // never overwrites the heads needed by the active profile's next PRI.
    (* ram_style="distributed" *) reg [383:0] startup_memory [0:CACHE_DEPTH*16-1];
    reg [383:0] startup_q;
    reg startup_read_valid, startup_read_verify;
    reg [5:0] startup_read_index;
    reg [159:0] startup_verify_meta;
    reg prepare_busy, prepare_buffer, prepared_buffer, active_buffer;
    reg [2:0] preparing_profile;
    reg [6:0] prepare_issue;
    reg [7:0] prepare_base;
    reg [2:0] prepare_head_mask;
    reg [1:0] hot_valid;
    reg [2:0] hot_profile [0:1];
    reg [2:0] hot_head_mask [0:1];
    reg [159:0] hot_meta [0:1][0:2];
    wire [191:0] first_phase [0:15],second_phase [0:15],third_phase [0:15];
    wire [191:0] first_amplitude [0:15],second_amplitude [0:15],third_amplitude [0:15];
    wire [3:0] hot_store_valid;
    wire [5:0] hot_store_index [0:3];
    reg [159:0] first_meta [0:CACHE_DEPTH-1];
    reg [15:0] cache_written [0:CACHE_DEPTH-1];
    reg [CACHE_DEPTH-1:0] cache_meta_written, cache_length_nonzero;
    // A simultaneous COMMIT/START consumes the prepared heads on that edge.
    // Other starts (including repeated PRI) retain the committed profile.
    wire selected_hot_buffer=PROFILE_COUNT==1 ? 1'b0 : EARLY_COMMIT ? active_buffer :
        (commit_prepared ? prepared_buffer : active_buffer);
    wire selected_hot_valid=hot_valid[selected_hot_buffer] &&
        hot_profile[selected_hot_buffer]==profile_index &&
        (!commit_prepared || prepared_valid);
    wire profile_ok = profile_index<PROFILE_COUNT && (agile_layout || profile_index==0);
    // Readiness is registered at PREPARE. Runtime START never traverses
    // cold-written lane bitmaps or cold metadata arrays.
    wire configuration_ok = profile_ok && selected_hot_valid && hot_head_mask[selected_hot_buffer][0] &&
        segment_count>=1 && segment_count<=(agile_layout?32:2048) && total_words!=0 &&
        (segment_count<2 || hot_head_mask[selected_hot_buffer][1]) &&
        (segment_count<3 || hot_head_mask[selected_hot_buffer][2]);
    wire last_now=active && ce && word_tail && segment_tail && last_segment;
    wire cold_busy=cold_wr || meta_wr || verify_rd || compact_wr || compact_verify;
    wire accept_start=start && !fault && !stop && (!active || last_now) && configuration_ok && !cold_busy;
    wire [11:0] next_segment=current_segment+1'b1;
    wire [1:0] next_slot=next_segment[1:0];
    wire next_available=queue_valid[next_slot] && queue_segment[next_slot]==next_segment && queued_meta[next_slot][159:128]!=0;
    wire missing_next=active && ce && segment_left==1 && words_left>1 &&
        (next_segment>=run_segments || !next_available);
    wire length_mismatch=active && ce && (words_left==0 || segment_left==0 ||
        (words_left==1 && (segment_left!=1 || next_segment!=run_segments)));
    wire write_window=!active && !start && !prepare_busy;
    wire warm_write=cold_wr && write_window && head_address_ok(cold_addr);
    wire metadata_write=meta_wr && write_window && head_address_ok(meta_addr);
    wire descriptor_write=compact_wr && write_window && address_ok(compact_addr);
    wire verify_compact_read=compact_verify && write_window && !cold_wr && !meta_wr && !compact_wr && address_ok(compact_verify_addr);
    wire prefetch_request=active && !start && !stop && !fault && pf_state==PF_IDLE &&
        issue_segment<run_segments && {1'b0,issue_segment}<=({1'b0,current_segment}+13'd3) && !queue_valid[issue_segment[1:0]];
    wire [13:0] issue_address={run_profile,issue_segment[10:0]};
    wire descriptor_read=verify_compact_read || prefetch_request;
    wire [10:0] descriptor_read_address=pool_address(verify_compact_read?compact_verify_addr:issue_address);
    wire [10:0] issue_pool_address=pool_address(issue_address);
    reg [4:0] pf_presence_bank;
    reg [31:0] pf_presence_rows;
    reg pf_descriptor_present;
    // Match the two existing BRAM read/capture stages. The descriptor bitmap
    // is frozen during playback. Splitting its lookup keeps the 2048-entry
    // mux off both the prefetch-state input and the fault quarantine input.
    always @(posedge wave_clk) begin
        if(prefetch_request)pf_presence_bank<=issue_pool_address[10:6];
        if(pf_state==PF_READ)pf_descriptor_present<=pf_presence_rows[pf_presence_bank];
    end
    generate for(genvar bank=0;bank<32;bank=bank+1)begin:g_pf_presence
        wire [63:0] written=descriptor_written[bank*64+:64];
        always @(posedge wave_clk)
            if(prefetch_request)pf_presence_rows[bank]<=written[issue_pool_address[5:0]];
    end endgenerate
    wire prepare_profile_ok=prepare_profile<PROFILE_COUNT && (agile_layout || prepare_profile==0);
    wire prepare_ready=prepare_profile_ok && profile_ready[prepare_profile];
    wire prepare_request=prepare && !prepare_busy && !cold_busy && !commit_prepared && !fault && prepare_ready;
    wire startup_verify_request=verify_rd && write_window && !cold_wr && !meta_wr && !compact_wr && head_address_ok(verify_addr);
    wire startup_prepare_read=prepare_busy && prepare_issue<48;
    wire startup_read=startup_verify_request || startup_prepare_read;
    wire [7:0] startup_read_address=startup_verify_request ?
        (verify_addr[13:11]*48+verify_addr[10:0]*16+verify_lane) :
        (prepare_base+prepare_issue);
    wire cold_mutation=cold_wr || meta_wr || compact_wr;
    wire commit_ok=prepared_valid && hot_valid[prepared_buffer] && !prepare_busy && !prepare && !cold_busy;
    // Fixed-amplitude profiles retain the wire/readback layout, but cannot
    // smuggle a dynamic envelope into the static execution column.
    // Segment zero seeds the static gain. Its admission cannot depend on the
    // old gain being overwritten: for segment zero the cross-segment equality
    // clause of static_compact_bad is inactive. Keep that read/compare path
    // out of the static-amplitude RAM write enable, with identical validation.
    wire static_seed_valid=compact_data[511:320]==0 &&
        $signed(compact_data[319:256])>=0 &&
        $signed(compact_data[319:256])<=AMP_ONE;
    wire static_compact_bad=!quality_mode && compact_wr && address_ok(compact_addr) &&
        (compact_data[511:320]!=0 || $signed(compact_data[319:256])<0 ||
         $signed(compact_data[319:256])>AMP_ONE ||
         (compact_addr[10:0]!=0 && (!static_written[compact_addr[13:11]] ||
           compact_data[319:256]!=static_amplitude[compact_addr[13:11]])));
    wire static_head_bad=!quality_mode && cold_wr && head_address_ok(cold_addr) &&
        (cold_data[383:256]!=0 || !static_written[cold_addr[13:11]] ||
         cold_data[255:192]!=static_amplitude[cold_addr[13:11]]);
    wire static_meta_bad=!quality_mode && meta_wr && meta_data[127:64]!=0;
    wire signed [64:0] next_amp [0:15], next_amp_d1 [0:15], next_amp_d2 [0:15];
    wire fault_event,payload_start;
    wire candidate_word=active && ce && !stop && !fault;
    wire segment_load=candidate_word && segment_left==1;
    // The engine supplies physically separate FFs with the SAME event value
    // on the SAME edge as scalar start. Standalone benches retain scalar mode.
    // Bits0..15 own current lanes,16..31 own queued lanes. No extra pipeline.
    wire [15:0] current_start_local=LOCAL_START_COPIES ? start_copies[15:0] : {16{start}};
    wire [15:0] queued_start_local=LOCAL_START_COPIES ? start_copies[31:16] : {16{start}};
    wire step_stall=active && !ce && !stop && !fault;
    wire missing_descriptor=pf_state==PF_CAPTURE && !pf_descriptor_present;
    // Three additional word-clock stages quarantine data until all checks
    // corresponding to that word are registered. No wide arithmetic result
    // drives current/queued metadata, the preparer, or runtime CE/reset.
    // Use flip-flops for the three phase stages. The historical SRL mapping
    // left 13 hold violations on the paths to phase_word.
    (* SHREG_EXTRACT="NO" *) reg [511:0] phase_a,phase_b,phase_c;
    reg [255:0] amplitude_a,amplitude_b,amplitude_c;
    reg [31:0] index_a,index_b,index_c;
    reg [2:0] valid_pipe,first_pipe,last_pipe;
    wire [15:0] amplitude_bad_a;
    reg [3:0] amplitude_bad_b;
    reg [15:0] basic_bad_a;
    reg basic_bad_b,bad_c;
    reg underflow_a,underflow_b,underflow_c;
    genvar g;
    // Four local transfer registers reduce each BRAM output bit's fanout
    // from all heads/lanes/buffers to four FFs. Each group then writes only
    // its four lanes. Payload FFs deliberately have no wide reset tree.
    generate for(genvar group=0;group<4;group=group+1)begin:g_hot
        (* ram_style="registers" *) reg [191:0] hot_phase [0:HOT_BUFFERS-1][0:2][0:3];
        // QUALITY has one profile; STOP/reload separates it from other modes.
        // Its envelope heads need no three-profile/active-prepared replication.
        (* ram_style="registers" *) reg [191:0] hot_amplitude [0:2][0:3];
        (* keep="true" *) reg [383:0] transfer_data;
        reg [5:0] transfer_index;
        reg transfer_valid;
        (* keep="true" *) reg [23:0] phase_write_token;
        (* keep="true" *) reg [13:0] amplitude_write_token;
        assign hot_store_valid[group]=transfer_valid;
        assign hot_store_index[group]=transfer_index;
        always @(posedge wave_clk)begin
            if(!resetn)begin transfer_valid<=0;phase_write_token<=0;amplitude_write_token<=0;end
            else begin
                transfer_valid<=startup_read_valid && !startup_read_verify &&
                    startup_read_index[3:2]==group && prepare_busy && !fault_event;
                phase_write_token<=0;amplitude_write_token<=0;
                if(startup_read_valid && !startup_read_verify &&
                   startup_read_index[3:2]==group && prepare_busy && !fault_event)begin
                    phase_write_token[prepare_buffer*12+startup_read_index[5:4]*4+startup_read_index[1:0]]<=1;
                    if(quality_mode)
                        amplitude_write_token[startup_read_index[5:4]*4+startup_read_index[1:0]]<=1;
                end
                if(startup_read_valid && !startup_read_verify && startup_read_index[3:2]==group)begin
                    transfer_data<=prepare_head_mask[startup_read_index[5:4]] ? startup_q : 384'd0;
                    transfer_index<=startup_read_index;
                end

            end
            // Tokens and validity reset; payload is deliberately not reset
            // qualified. A reset-edge stale token can only touch invalid heads.
                // Decode buffer/head/lane/mode in the EXISTING transfer stage.
                // Only the local one-hot token drives each 192-bit payload CE.
                // A discarded write cannot revive hot_valid after a fault.
                for(integer buffer_index=0;buffer_index<HOT_BUFFERS;buffer_index=buffer_index+1)
                    for(integer head=0;head<3;head=head+1)
                        for(integer lane=0;lane<4;lane=lane+1)
                            if(phase_write_token[buffer_index*12+head*4+lane])
                                hot_phase[buffer_index][head][lane]<=transfer_data[191:0];
                for(integer head=0;head<3;head=head+1)
                    for(integer lane=0;lane<4;lane=lane+1)
                        if(amplitude_write_token[head*4+lane])
                            hot_amplitude[head][lane]<=transfer_data[383:192];
        end
        for(genvar local_lane=0;local_lane<4;local_lane=local_lane+1)begin:g_lane
            for(genvar head=0;head<3;head=head+1)begin:g_head_select
                for(genvar slice=0;slice<3;slice=slice+1)begin:g_slice
                    // Early COMMIT registers one bank selector per64bit leaf
                    // on edge E. START consumes it on E+1, with no late
                    // active_enable/commit mux in the wide payload path.
                    (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg bank;
                    always @(posedge wave_clk)
                        if(EARLY_COMMIT && commit_early && commit_ok)bank<=prepared_buffer;
                    wire select_bank=PROFILE_COUNT==1 ? 1'b0 : EARLY_COMMIT ? bank : selected_hot_buffer;
                    if(head==0)assign first_phase[group*4+local_lane][slice*64+:64]=hot_phase[select_bank][head][local_lane][slice*64+:64];
                    if(head==1)assign second_phase[group*4+local_lane][slice*64+:64]=hot_phase[select_bank][head][local_lane][slice*64+:64];
                    if(head==2)assign third_phase[group*4+local_lane][slice*64+:64]=hot_phase[select_bank][head][local_lane][slice*64+:64];
                end
            end
            assign first_amplitude[group*4+local_lane]=hot_amplitude[0][local_lane];
            assign second_amplitude[group*4+local_lane]=hot_amplitude[1][local_lane];
            assign third_amplitude[group*4+local_lane]=hot_amplitude[2][local_lane];
        end
    end endgenerate
    wire [15:0] lane_gain [0:15];
    wire lane_quality [0:15];
    generate for(genvar gain_lane=0;gain_lane<16;gain_lane=gain_lane+1)begin:g_local_gain
        (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg [15:0] gain_value;
        (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg quality_value;
        always @(posedge wave_clk)if(accept_start)begin
            gain_value<=static_gain[profile_index];quality_value<=quality_mode;
        end
        assign lane_gain[gain_lane]=LOCAL_PAYLOAD_COPIES ? gain_value : run_gain;
        assign lane_quality[gain_lane]=LOCAL_PAYLOAD_COPIES ? quality_value : run_quality;
    end endgenerate
    wire [15:0] step_load_local;
    wire [1:0] step_slot_local [0:15];
    wire [127:0] recurrence_step [0:15];
    generate for(genvar step_group=0;step_group<16;step_group=step_group+1)begin:g_step
        (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg [127:0] local_step;
        assign recurrence_step[step_group]=local_step;
        for(genvar slice=0;slice<2;slice=slice+1)begin:g_slice
            (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg bank;
            always @(posedge wave_clk)
                if(EARLY_COMMIT && commit_early && commit_ok)bank<=prepared_buffer;
            wire step_bank=EARLY_COMMIT ? bank : selected_hot_buffer;
            always @(posedge wave_clk)begin
                if(LOCAL_PAYLOAD_COPIES ? payload_start_copies[step_group*6+2] : current_start_local[step_group])
                    local_step[slice*64+:64]<=hot_meta[step_bank][0][slice*64+:64];
                else if(step_load_local[step_group])
                    local_step[slice*64+:64]<=queued_meta[step_slot_local[step_group]][slice*64+:64];
            end
        end
    end endgenerate
    generate for(g=0;g<16;g=g+1)begin:g_amp
        assign next_amp[g]=$signed({current_amplitude[g][63],current_amplitude[g][63:0]})+$signed({current_amplitude[g][127],current_amplitude[g][127:64]});
        assign next_amp_d1[g]=$signed({current_amplitude[g][127],current_amplitude[g][127:64]})+$signed({current_amplitude[g][191],current_amplitude[g][191:128]});
        assign next_amp_d2[g]=$signed({current_amplitude[g][191],current_amplitude[g][191:128]})+$signed({recurrence_step[g][127],recurrence_step[g][127:64]});
        // Each A-edge reason stays next to its lane arithmetic. In particular
        // each 65-bit sum's two high bits feed a local one-bit register, rather
        // than routing three full-carry endpoints to one centralized A FF.
        // B reduction and C quarantine timestamps remain exactly unchanged.
        (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg [4:0] reason_a;
        assign amplitude_bad_a[g]=|reason_a;
        always @(posedge wave_clk)begin
            if(!resetn)reason_a<=0;
            else begin
                reason_a[0]<=candidate_word && lane_quality[g] &&
                    $signed({current_amplitude[g][63],current_amplitude[g][63:0]}) < -AMP_HALF_LSB;
                reason_a[1]<=candidate_word && lane_quality[g] &&
                    $signed({current_amplitude[g][63],current_amplitude[g][63:0]}) > AMP_ONE;
                reason_a[2]<=candidate_word && lane_quality[g] && segment_left>1 &&
                    (next_amp[g][64]!=next_amp[g][63]);
                reason_a[3]<=candidate_word && lane_quality[g] && segment_left>1 &&
                    (next_amp_d1[g][64]!=next_amp_d1[g][63]);
                reason_a[4]<=candidate_word && lane_quality[g] && segment_left>1 &&
                    (next_amp_d2[g][64]!=next_amp_d2[g][63]);
            end
        end
    end endgenerate
    generate for(g=0;g<8;g=g+1)begin:g_ready
        if(g<PROFILE_COUNT)assign profile_ready[g]=cache_written[g*3]==16'hffff && cache_meta_written[g*3] &&
            descriptor_written[agile_layout?g*32:0] && (agile_layout || g==0) && (quality_mode || static_written[g]);
        else assign profile_ready[g]=1'b0;
    end endgenerate
    // Only registered check results reach the fault latch. The unchecked
    // recurrence may speculate for three clocks; no corresponding bad word
    // can leave the quarantine pipeline as valid output.
    assign fault_event=bad_c;
    wire emit_word=candidate_word;
    always @(posedge wave_clk)begin
        if(!resetn)begin
            valid_pipe<=0;first_pipe<=0;last_pipe<=0;
            amplitude_bad_b<=0;
            basic_bad_a<=0;basic_bad_b<=0;bad_c<=0;
            underflow_a<=0;underflow_b<=0;underflow_c<=0;
            out_valid<=0;out_first<=0;out_last<=0;word_index<=0;
        end else begin
            for(integer group=0;group<4;group=group+1)
                amplitude_bad_b[group]<=|amplitude_bad_a[group*4+:4];
            // Register independent reasons on the original A edge, then
            // reduce on the original B edge. Quarantine latency is unchanged.
            basic_bad_a[0]<=!fault && static_compact_bad;
            basic_bad_a[1]<=!fault && static_head_bad;
            basic_bad_a[2]<=!fault && static_meta_bad;
            basic_bad_a[3]<=!fault && quality_mode && agile_layout;
            basic_bad_a[4]<=!fault && prepare && !prepare_request;
            basic_bad_a[5]<=!fault && (commit_prepared || (EARLY_COMMIT && commit_early)) && !commit_ok;
            basic_bad_a[6]<=!fault && cold_wr && (!write_window || !head_address_ok(cold_addr));
            basic_bad_a[7]<=!fault && meta_wr && (!write_window || !head_address_ok(meta_addr));
            basic_bad_a[8]<=!fault && compact_wr && (!write_window || !address_ok(compact_addr) || compact_data[543:512]==0 || compact_data[63:60]!=0);
            basic_bad_a[9]<=!fault && verify_rd && (!write_window || cold_wr || meta_wr || compact_wr || !head_address_ok(verify_addr));
            basic_bad_a[10]<=!fault && compact_verify && !verify_compact_read;
            basic_bad_a[11]<=!fault && start && !stop && !accept_start;
            basic_bad_a[12]<=!fault && step_stall;
            basic_bad_a[13]<=!fault && (missing_descriptor || pf_state>PF_LANES);
            basic_bad_a[14]<=!fault && candidate_word && missing_next;
            basic_bad_a[15]<=!fault && candidate_word && length_mismatch;
            basic_bad_b<=|basic_bad_a;
            bad_c<=basic_bad_b || (|amplitude_bad_b);
            underflow_a<=!fault && (step_stall || missing_descriptor ||
                (candidate_word && (missing_next || length_mismatch)));
            underflow_b<=underflow_a;underflow_c<=underflow_b;
            valid_pipe<={valid_pipe[1:0],candidate_word};
            first_pipe<={first_pipe[1:0],candidate_word && current_word==0};
            last_pipe<={last_pipe[1:0],candidate_word && words_left==1};
            out_valid<=valid_pipe[2] && !bad_c && !fault && !stop;
            out_first<=first_pipe[2] && valid_pipe[2] && !bad_c && !fault && !stop;
            out_last<=last_pipe[2] && valid_pipe[2] && !bad_c && !fault && !stop;
            word_index<=index_c;
            if(stop || fault || fault_event)begin valid_pipe<=0;first_pipe<=0;last_pipe<=0;end
        end
    end
    // Payload registers intentionally have no reset and no fault-dependent CE.
    // Valid metadata alone decides whether downstream logic may publish them.
    always @(posedge wave_clk)begin
        for(integer lane=0;lane<16;lane=lane+1)begin
            phase_a[lane*32+:32]<=rounded_phase(current_phase[lane][59:0]);
            amplitude_a[lane*16+:16]<=lane_quality[lane] ? rounded_amplitude($signed(current_amplitude[lane][63:0])) : lane_gain[lane];
        end
        index_a<=current_word;index_b<=index_a;index_c<=index_b;
        phase_b<=phase_a;phase_c<=phase_b;phase_word<=phase_c;
        amplitude_b<=amplitude_a;amplitude_c<=amplitude_b;amplitude_word<=amplitude_c;
    end

    // Two independent polynomial columns (phase / QUALITY amplitude), each
    // expanded sequentially across lanes. Constant products are split over
    // registered stages; no exponential or fitting is performed here.
    reg [63:0] seed[0:1],d1[0:1],d2[0:1],d3[0:1];
    reg [63:0] part16[0:1],part120[0:1],part560[0:1],sum1[0:1],sum2[0:1];
    reg [63:0] inc16[0:1],inc120[0:1],second256[0:1],second3840[0:1];
    reg [63:0] word_d1[0:1],word_d2[0:1],word_d3[0:1],word_inc[0:1];
    reg [31:0] pf_length;
    (* keep="true" *) reg [383:0] pf_payload [0:3][0:1];
    reg [1:0] pf_payload_lane [0:3],pf_payload_slot [0:3];
    reg [11:0] pf_payload_segment [0:3];
    reg [3:0] pf_payload_valid;
    (* keep="true" *) reg [15:0] pf_phase_write_token [0:3],pf_amplitude_write_token [0:3];
    reg [159:0] pf_payload_meta;
    wire prefetch_retire=pf_payload_valid[3] && pf_payload_lane[3]==2;
    generate for(genvar pg=0;pg<4;pg=pg+1)begin:g_pf_distribute
        always @(posedge wave_clk)begin
            if(!resetn)begin
                pf_payload_valid[pg]<=0;pf_phase_write_token[pg]<=0;pf_amplitude_write_token[pg]<=0;
            end
            else begin
                pf_payload_valid[pg]<=pf_state==PF_LANES && pf_lane[3:2]==pg &&
                    !stop && !fault_event && !payload_start;
                pf_phase_write_token[pg]<=0;pf_amplitude_write_token[pg]<=0;
                if(pf_state==PF_LANES && pf_lane[3:2]==pg && !stop && !fault_event && !payload_start)begin
                    pf_phase_write_token[pg][{pf_slot,pf_lane[1],1'b0}+:2]<=2'b11;
                    if(run_quality)pf_amplitude_write_token[pg][{pf_slot,pf_lane[1],1'b0}+:2]<=2'b11;
                end
                if(pf_state==PF_LANES && pf_lane[3:2]==pg)begin
                    pf_payload[pg][0]<={word_d2[1],word_d1[1],seed[1],word_d2[0],word_d1[0],seed[0]};
                    pf_payload[pg][1]<={word_d2[1]+(d3[1]<<8),word_d1[1]+word_inc[1],seed[1]+d1[1],
                        word_d2[0]+(d3[0]<<8),word_d1[0]+word_inc[0],seed[0]+d1[0]};
                    pf_payload_lane[pg]<=pf_lane[1:0];pf_payload_slot[pg]<=pf_slot;pf_payload_segment[pg]<=pf_segment;
                end
            end
        end
    end endgenerate
    always @(posedge wave_clk)
        if(pf_state==PF_LANES && pf_lane==14)pf_payload_meta<={pf_length,word_d3[1],word_d3[0]};
    always @(posedge wave_clk)begin
        if(descriptor_write)descriptors[pool_address(compact_addr)]<=compact_data;
        if(descriptor_read)descriptor_q<=descriptors[descriptor_read_address];
        if(warm_write)startup_memory[cold_addr[13:11]*48+cold_addr[10:0]*16+cold_lane]<=cold_data;
        if(startup_read)startup_q<=startup_memory[startup_read_address];
    end

    integer prep_h;
    always @(posedge wave_clk)begin
        if(!resetn)begin
            prepare_done<=0;prepared_valid<=0;prepare_busy<=0;prepare_issue<=0;prepare_base<=0;
            prepare_buffer<=0;prepared_buffer<=0;active_buffer<=0;preparing_profile<=0;
            prepare_head_mask<=0;hot_valid<=0;hot_profile[0]<=0;hot_profile[1]<=0;hot_head_mask[0]<=0;hot_head_mask[1]<=0;
            startup_read_valid<=0;startup_read_verify<=0;startup_read_index<=0;startup_verify_meta<=0;
        end else begin
            prepare_done<=0;startup_read_valid<=startup_read;startup_read_verify<=startup_verify_request;
            if(startup_prepare_read)begin startup_read_index<=prepare_issue[5:0];prepare_issue<=prepare_issue+1'b1;end
            if(startup_verify_request)startup_verify_meta<=first_meta[verify_addr[13:11]*3+verify_addr[10:0]];
            if((EARLY_COMMIT ? commit_early : commit_prepared) && commit_ok)active_buffer<=prepared_buffer;
            if(prepare_request)begin
                prepared_valid<=0;
                if(hot_valid[active_buffer] && hot_profile[active_buffer]==prepare_profile)begin
                    prepared_buffer<=active_buffer;prepared_valid<=1;prepare_done<=1;
                end else if(PROFILE_COUNT>1 && hot_valid[!active_buffer] && hot_profile[!active_buffer]==prepare_profile)begin
                    prepared_buffer<=!active_buffer;prepared_valid<=1;prepare_done<=1;
                end else begin
                    prepare_busy<=1;prepare_buffer<=PROFILE_COUNT==1 ? 1'b0 : !active_buffer;preparing_profile<=prepare_profile;
                    hot_valid[PROFILE_COUNT==1 ? 1'b0 : !active_buffer]<=0;prepare_issue<=0;
                    case(prepare_profile)0:prepare_base<=0;1:prepare_base<=48;default:prepare_base<=96;endcase
                    for(prep_h=0;prep_h<3;prep_h=prep_h+1)
                        prepare_head_mask[prep_h]<=cache_meta_written[prepare_profile*3+prep_h] && cache_written[prepare_profile*3+prep_h]==16'hffff && cache_length_nonzero[prepare_profile*3+prep_h];
                end
            end
            // This edge also retires the final local payload write.
            if(hot_store_valid[3] && hot_store_index[3]==47 && prepare_busy)begin
                prepare_busy<=0;prepared_buffer<=prepare_buffer;prepared_valid<=1;prepare_done<=1;
                hot_valid[prepare_buffer]<=1;hot_profile[prepare_buffer]<=preparing_profile;hot_head_mask[prepare_buffer]<=prepare_head_mask;
                for(prep_h=0;prep_h<3;prep_h=prep_h+1)
                    hot_meta[prepare_buffer][prep_h]<=prepare_head_mask[prep_h] ? first_meta[preparing_profile*3+prep_h] : 160'd0;
            end
            if(cold_mutation || fault_event)begin
                prepared_valid<=0;hot_valid<=0;prepare_busy<=0;prepare_done<=0;startup_read_valid<=0;
            end
        end
    end

    // Local recurrence executes independently of the quarantined check tree.
    // START replaces every live state before any word can become valid.
    // Load payload directly on START. Legality controls only metadata below;
    // a rejected START is tagged in basic_bad_a on this same edge and cannot
    // retire from the three-stage quarantine. This avoids routing last_now /
    // full start validation back through every startup/queue payload enable.
    assign payload_start=start;
    // Payload source selection is registered before the consuming edge.
    // Predicate at edge E describes the metadata that will be live at E+1:
    // START -> first length; boundary -> incoming length; otherwise length2.
    // Invalid speculative tokens cannot publish through the unchanged A/B/C
    // quarantine. Scalar mode retains the legacy same-edge API.
    generate for(genvar lane=0;lane<16;lane=lane+1)begin:g_runtime_lane
        for(genvar column=0;column<2;column=column+1)begin:g_column
            for(genvar slice=0;slice<3;slice=slice+1)begin:g_slice
                (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg boundary_next;
                (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg [1:0] next_slot_local;
                wire start_leaf=LOCAL_PAYLOAD_COPIES ? payload_start_copies[lane*6+column*3+slice] : current_start_local[lane];
                wire boundary_leaf=LOCAL_PAYLOAD_COPIES ? boundary_next : segment_load;
                wire [1:0] slot_leaf=LOCAL_PAYLOAD_COPIES ? next_slot_local : next_slot;
                (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg prepared_quality_leaf;
                always @(posedge wave_clk)
                    if(EARLY_COMMIT && commit_early && commit_ok)prepared_quality_leaf<=quality_mode;
                wire quality_start_leaf=EARLY_COMMIT ? prepared_quality_leaf : quality_mode;
                if(column==0 && slice==2)begin:g_step_control
                    assign step_load_local[lane]=boundary_leaf;
                    assign step_slot_local[lane]=slot_leaf;
                end
                always @(posedge wave_clk)begin
                    if(!resetn)begin boundary_next<=0;next_slot_local<=1;end
                    else if(current_start_local[lane])begin
                        boundary_next<=hot_meta[selected_hot_buffer][0][159:128]==1;
                        next_slot_local<=1;
                    end else if(candidate_word && segment_left==1)begin
                        boundary_next<=words_left>1 && queued_meta[next_slot][159:128]==1;
                        next_slot_local<=next_slot+2'd1;
                    end else begin
                        boundary_next<=candidate_word && segment_left==2;
                    end
                end
                if(column==0)begin:g_phase
                    always @(posedge wave_clk)begin
                        if(start_leaf)current_phase[lane][slice*64+:64]<=first_phase[lane][slice*64+:64];
                        else if(boundary_leaf)current_phase[lane][slice*64+:64]<=queued_phase[lane][slot_leaf][slice*64+:64];
                        else if(slice==0)current_phase[lane][63:0]<={4'b0,current_phase[lane][59:0]+current_phase[lane][123:64]};
                        else if(slice==1)current_phase[lane][127:64]<={4'b0,current_phase[lane][123:64]+current_phase[lane][187:128]};
                        else current_phase[lane][191:128]<={4'b0,current_phase[lane][187:128]+recurrence_step[lane][59:0]};
                    end
                end else begin:g_amplitude
                    always @(posedge wave_clk)begin
                        if(start_leaf && quality_start_leaf)current_amplitude[lane][slice*64+:64]<=first_amplitude[lane][slice*64+:64];
                        else if(boundary_leaf && lane_quality[lane])current_amplitude[lane][slice*64+:64]<=queued_amplitude[lane][slot_leaf][slice*64+:64];
                        else if(slice==0)current_amplitude[lane][63:0]<=next_amp[lane][63:0];
                        else if(slice==1)current_amplitude[lane][127:64]<=next_amp_d1[lane][63:0];
                        else current_amplitude[lane][191:128]<=next_amp_d2[lane][63:0];
                    end
                end
                for(genvar head=0;head<2;head=head+1)begin:g_queue_head
                    wire queue_start_leaf=LOCAL_PAYLOAD_COPIES ? payload_start_copies[96+lane*12+head*6+column*3+slice] : queued_start_local[lane];
                    for(genvar slot=0;slot<4;slot=slot+1)begin:g_queue_slot
                        if((head==0 && slot!=2) || (head==1 && slot==2))begin:g_owner
                        if(column==0)begin:g_phase
                            always @(posedge wave_clk)begin
                                if(queue_start_leaf)begin
                                    if(slot==head+1)queued_phase[lane][slot][slice*64+:64]<=head==0 ? second_phase[lane][slice*64+:64] : third_phase[lane][slice*64+:64];
                                end else if(pf_phase_write_token[lane/4][slot*4+lane%4])
                                    queued_phase[lane][slot][slice*64+:64]<=pf_payload[lane/4][lane%2][slice*64+:64];
                            end
                        end else begin:g_amplitude
                            always @(posedge wave_clk)begin
                                if(queue_start_leaf)begin
                                    if(slot==head+1 && quality_start_leaf)queued_amplitude[lane][slot][slice*64+:64]<=head==0 ? second_amplitude[lane][slice*64+:64] : third_amplitude[lane][slice*64+:64];
                                end else if(pf_amplitude_write_token[lane/4][slot*4+lane%4])
                                    queued_amplitude[lane][slot][slice*64+:64]<=pf_payload[lane/4][lane%2][192+slice*64+:64];
                            end
                        end
                        end
                    end
                end
            end
        end
    end endgenerate
    always @(posedge wave_clk)begin
        if(payload_start)begin
            queued_meta[1]<=hot_meta[selected_hot_buffer][1];queued_meta[2]<=hot_meta[selected_hot_buffer][2];
        end else if(prefetch_retire)queued_meta[pf_payload_slot[3]]<=pf_payload_meta;
    end

    // Expander payload has local state-decode enables. Immediate fault and
    // queue-valid handling remains below; a fault edge may compute unused
    // payload, but cannot publish it. A new PF_CAPTURE/PARTS/SUMS/INIT sequence
    // overwrites every value before the next lane becomes valid. Do not feed
    // fault_event (length/availability/arithmetic checks) into these wide CEs.
    always @(posedge wave_clk)begin
        if(!stop && !start)begin
            case(pf_state)
                PF_CAPTURE:begin
                    seed[0]<=descriptor_q[63:0];d1[0]<=descriptor_q[127:64];d2[0]<=descriptor_q[191:128];d3[0]<=descriptor_q[255:192];
                    if(run_quality)begin
                        seed[1]<=descriptor_q[319:256];d1[1]<=descriptor_q[383:320];d2[1]<=descriptor_q[447:384];d3[1]<=descriptor_q[511:448];
                    end
                end
                PF_PARTS:begin
                    for(integer column=0;column<2;column=column+1)if(column==0 || run_quality)begin
                        part16[column]<=d1[column]<<4;
                        part120[column]<=(d2[column]<<7)-(d2[column]<<3);
                        part560[column]<=(d3[column]<<9)+(d3[column]<<5)+(d3[column]<<4);
                        inc16[column]<=d2[column]<<4;inc120[column]<=(d3[column]<<7)-(d3[column]<<3);
                        second256[column]<=d2[column]<<8;second3840[column]<=(d3[column]<<12)-(d3[column]<<8);
                        word_d3[column]<=d3[column]<<12;
                    end
                end
                PF_SUMS:begin
                    for(integer column=0;column<2;column=column+1)if(column==0 || run_quality)begin
                        sum1[column]<=part16[column]+part120[column];sum2[column]<=part560[column];
                        word_d2[column]<=second256[column]+second3840[column];word_inc[column]<=inc16[column]+inc120[column];
                    end
                end
                PF_INIT:for(integer column=0;column<2;column=column+1)if(column==0 || run_quality)word_d1[column]<=sum1[column]+sum2[column];
                PF_LANES:if(pf_lane!=14)begin
                    for(integer column=0;column<2;column=column+1)if(column==0 || run_quality)begin
                        seed[column]<=seed[column]+(d1[column]<<1)+d2[column];
                        d1[column]<=d1[column]+(d2[column]<<1)+d3[column];
                        d2[column]<=d2[column]+(d3[column]<<1);
                        word_d1[column]<=word_d1[column]+(word_inc[column]<<1)+(d3[column]<<4);
                        word_inc[column]<=word_inc[column]+(d3[column]<<5);
                        word_d2[column]<=word_d2[column]+(d3[column]<<9);
                    end
                end
                default:;
            endcase
        end
    end

    // A prefetch request already excludes START, STOP and a latched fault.
    // Keep these address registers independent of the unrelated START
    // acceptance mux, retaining the original fault-event priority exactly.
    always @(posedge wave_clk)begin
        if(!resetn)begin pf_segment<=0;pf_slot<=0;end
        else if(prefetch_request && !fault_event)begin
            pf_segment<=issue_segment;pf_slot<=issue_segment[1:0];
        end
    end

    integer k,cache_index;
    always @(posedge wave_clk)begin
        if(!resetn)begin
            active<=0;fault<=0;underflow<=0;run_quality<=0;run_gain<=0;static_written<=0;
            verify_valid<=0;verify_data<=0;verify_meta<=0;
            compact_verify_data<=0;compact_verify_valid<=0;read_verify_pending<=0;
            descriptor_written<=0;cache_meta_written<=0;cache_length_nonzero<=0;
            run_profile<=0;run_segments<=0;current_segment<=0;issue_segment<=0;
            words_left<=0;segment_left<=0;current_word<=0;queue_valid<=0;
            word_tail<=0;segment_tail<=0;last_segment<=0;
            pf_state<=PF_IDLE;pf_lane<=0;pf_length<=0;
            for(k=0;k<CACHE_DEPTH;k=k+1)cache_written[k]<=0;
            for(k=0;k<4;k=k+1)queue_segment[k]<=0;
        end else begin
            verify_valid<=0;compact_verify_valid<=0;
            read_verify_pending<=verify_compact_read;
            if(read_verify_pending)begin compact_verify_data<=descriptor_q;compact_verify_valid<=1;end
            if(descriptor_write)begin
                descriptor_written[pool_address(compact_addr)]<=1;
                if(!quality_mode && compact_addr[10:0]==0 && static_seed_valid)begin
                    static_amplitude[compact_addr[13:11]]<=compact_data[319:256];
                    static_gain[compact_addr[13:11]]<=rounded_amplitude($signed(compact_data[319:256]));
                    static_written[compact_addr[13:11]]<=1;
                end
            end
            if(startup_read_valid && startup_read_verify)begin
                verify_data<=startup_q;
                verify_meta<=startup_verify_meta;verify_valid<=1;
            end
            if(warm_write)begin
                cache_index=cold_addr[13:11]*3+cold_addr[10:0];
                if(cache_written[cache_index]==16'hffff && cache_meta_written[cache_index])begin
                    cache_written[cache_index]<=16'h1<<cold_lane;cache_meta_written[cache_index]<=0;
                end else cache_written[cache_index]<=cache_written[cache_index]|(16'h1<<cold_lane);
            end
            if(metadata_write)begin
                cache_index=meta_addr[13:11]*3+meta_addr[10:0];first_meta[cache_index]<=meta_data;
                cache_length_nonzero[cache_index]<=meta_data[159:128]!=0;cache_meta_written[cache_index]<=1;
                if(cache_written[cache_index]==16'hffff && cache_meta_written[cache_index])
                    cache_written[cache_index]<=(warm_write && cold_addr==meta_addr)?(16'h1<<cold_lane):16'h0;
            end
            if(clear_fault && !active && !basic_bad_a && !basic_bad_b && !bad_c &&
                !(|amplitude_bad_a) && !(|amplitude_bad_b))begin fault<=0;underflow<=0;end
            if(fault_event)begin
                fault<=1;active<=0;pf_state<=PF_IDLE;queue_valid<=0;
                if(underflow_c)underflow<=1;
            end else if(stop)begin active<=0;pf_state<=PF_IDLE;queue_valid<=0;end
            else if(accept_start)begin
                active<=1;run_profile<=profile_index;run_segments<=segment_count;current_segment<=0;issue_segment<=3;
                run_quality<=quality_mode;run_gain<=static_gain[profile_index];
                current_word<=0;words_left<=total_words;segment_left<=hot_meta[selected_hot_buffer][0][159:128];
                word_tail<=total_words==1;
                segment_tail<=hot_meta[selected_hot_buffer][0][159:128]==1;
                last_segment<=segment_count==1;
                pf_state<=PF_IDLE;queue_valid<={1'b0,(segment_count>2),(segment_count>1),1'b0};
                queue_segment[1]<=1;queue_segment[2]<=2;
            end else begin
                if(prefetch_retire)begin
                    queue_segment[pf_payload_slot[3]]<=pf_payload_segment[3];
                    queue_valid[pf_payload_slot[3]]<=1;
                end
                case(pf_state)
                    PF_IDLE:if(prefetch_request)pf_state<=PF_READ;
                    PF_READ:pf_state<=PF_CAPTURE;
                    PF_CAPTURE:begin
                        pf_length<=descriptor_q[543:512];
                        pf_state<=missing_descriptor ? PF_IDLE : PF_PARTS;
                    end
                    PF_PARTS:pf_state<=PF_SUMS;
                    PF_SUMS:pf_state<=PF_INIT;
                    PF_INIT:begin
                        pf_lane<=0;pf_state<=PF_LANES;
                    end
                    PF_LANES:begin
                        if(pf_lane==14)begin
                            issue_segment<=issue_segment+1'b1;pf_state<=PF_IDLE;
                        end else begin
                            pf_lane<=pf_lane+4'd2;
                        end
                    end
                    default:pf_state<=PF_IDLE;
                endcase
                if(emit_word)begin
                    current_word<=current_word+1'b1;words_left<=words_left-1'b1;
                    word_tail<=words_left==2;
                    if(words_left==1)begin active<=0;pf_state<=PF_IDLE;end
                    else if(segment_left==1)begin
                        current_segment<=next_segment;segment_left<=queued_meta[next_slot][159:128];
                        segment_tail<=queued_meta[next_slot][159:128]==1;
                        last_segment<=({1'b0,next_segment}+13'd1)=={1'b0,run_segments};
                        queue_valid[next_slot]<=0;
                    end else begin
                        segment_left<=segment_left-1'b1;
                        segment_tail<=segment_left==2;
                    end
                end
            end
        end
    end
endmodule
`default_nettype wire
