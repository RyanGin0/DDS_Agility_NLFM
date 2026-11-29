`timescale 1ns/1ps
module tb_parallel_phase;
    reg wave_clk=0; always #1.25 wave_clk=~wave_clk;
    reg resetn=0,ce=1,agile_layout=0,quality_mode=0,cold_wr=0,meta_wr=0,verify_rd=0;
    reg compact_wr=0,compact_verify=0,start=0,stop=0,clear_fault=0;
    reg prepare=0,commit_prepared=0;
    reg [2:0] prepare_profile=0;
    wire prepare_done,prepared_valid;
    reg [13:0] cold_addr=0,meta_addr=0,verify_addr=0,compact_addr=0,compact_verify_addr=0;
    reg [3:0] cold_lane=0,verify_lane=0;
    reg [383:0] cold_data=0;
    reg [159:0] meta_data=0;
    reg [543:0] compact_data=0;
    reg [2:0] profile_index=0;
    reg [11:0] segment_count=0;
    reg [31:0] total_words=0;
    wire [383:0] verify_data;wire [159:0] verify_meta;
    wire [543:0] compact_verify_data;
    wire verify_valid,compact_verify_valid,active,out_valid,out_first,out_last,underflow,fault;
    wire [7:0] profile_ready;wire [511:0] phase_word;wire [255:0] amplitude_word;wire [31:0] word_index;
    // Exercise the production branch; wildcard hookup must name this port.
    wire [31:0] start_copies={32{start}};
    wire commit_early=0;
    wire [287:0] payload_start_copies={288{start}};
    parallel_phase_generator #(.LOCAL_START_COPIES(1)) dut(.*);
    reg [63:0] pmodel[0:2][0:3], amodel[0:2][0:3];
    bit checking=0,ref_active=0;
    integer ref_profile=0,ref_word=0,ref_total=0;
    longint unsigned checks=0,words=0,reads=0;
    integer starts=0,lasts=0,negative_cases=0,max_prefetch=0,pf_started=-1,ticks=0;
    bit hot_suite=0;
    longint unsigned hot_values=0,hot_words=0;
    integer hot_starts=0,hot_lasts=0,hot_cases=0,max_hot_prepare=0;
    bit expected_valid,candidate_valid;
    bit [2:0] expected_pipe=0;
    integer expected_word_pipe[0:2],expected_profile_pipe[0:2],expected_total_pipe[0:2];
    integer emitted_word,emitted_profile,emitted_total;
    integer quality_words=0,quality_values=0,fault_cases=0,quarantined_words=0;
    integer invalid_start_good_words=0,invalid_start_word=-1,invalid_start_cycle;
    integer rejected_local_starts=0;
    longint unsigned nn,phase_value;
    longint signed amp_value;
    reg [31:0] expected_phase;
    reg [15:0] expected_amp;
    integer lane;

    // Independent closed Newton polynomial in sample time, not the DUT word
    // recurrence or lane expander. Divide combinatorial factors before multiply
    // so n=3,199,999 remains exact within unsigned64 intermediates.
    function automatic [63:0] choose2(input [63:0] n);
        begin choose2=n[0]?n*((n-1)/2):(n/2)*(n-1); end
    endfunction
    function automatic [63:0] choose3(input [63:0] n);
        reg [63:0] a,b,c;
        begin
            if(n<3)choose3=0;
            else begin
                a=n;b=n-1;c=n-2;
                if(!a[0])a=a/2;else b=b/2;
                if(a%3==0)a=a/3;else if(b%3==0)b=b/3;else c=c/3;
                choose3=a*b*c;
            end
        end
    endfunction
    function automatic [63:0] poly(input [63:0] p,d1,d2,d3,n);
        begin poly=p+n*d1+choose2(n)*d2+choose3(n)*d3; end
    endfunction
    function automatic [15:0] amp_round(input signed [63:0] x);
        reg [64:0] rounded;
        begin
            if(x<=0)amp_round=0;
            else begin rounded={1'b0,x}+65'd8796093022208; amp_round=rounded[64:44]>=65535?65535:rounded[59:44];end
        end
    endfunction
    // Fixed documented latency: three extra word clocks after recurrence
    // capture. The reference uses absolute polynomial sample indices, never
    // a fitted phase/time shift, and checks every output edge including gaps.
    always @(posedge wave_clk)begin
        ticks=ticks+1;
        if(resetn && start && !stop && !dut.accept_start)
            rejected_local_starts=rejected_local_starts+1;
        if(dut.prefetch_request)pf_started=ticks;
        if(dut.prefetch_retire && pf_started>=0)begin
            if(ticks-pf_started>max_prefetch)max_prefetch=ticks-pf_started;
            pf_started=-1;
        end
        expected_valid=checking && expected_pipe[2] && !stop;
        emitted_word=expected_word_pipe[2];emitted_profile=expected_profile_pipe[2];emitted_total=expected_total_pipe[2];
        candidate_valid=checking && ref_active && ce && !stop;
        for(integer delay_index=2;delay_index>0;delay_index=delay_index-1)begin
            expected_word_pipe[delay_index]=expected_word_pipe[delay_index-1];
            expected_profile_pipe[delay_index]=expected_profile_pipe[delay_index-1];
            expected_total_pipe[delay_index]=expected_total_pipe[delay_index-1];
        end
        expected_word_pipe[0]=ref_word;expected_profile_pipe[0]=ref_profile;expected_total_pipe[0]=ref_total;
        expected_pipe={expected_pipe[1:0],candidate_valid};
        if(!resetn || stop || !checking)begin expected_pipe=0;expected_valid=0;end
        if(candidate_valid)begin
            if(ref_word==ref_total-1)ref_active=0;else ref_word=ref_word+1;
        end
        if(start && checking)begin ref_active=1;ref_profile=profile_index;ref_word=0;ref_total=total_words;end
        #0.10;
        if(!resetn)ref_active=0;
        else if(checking)begin
            if(fault || underflow)$fatal(1,"COMPACT_FAIL unexpected fault p=%0d word=%0d seg=%0d",emitted_profile,emitted_word,dut.current_segment);
            if(out_valid!==expected_valid)$fatal(1,"COMPACT_FAIL valid gap word=%0d got=%b expected=%b",emitted_word,out_valid,expected_valid);
            if(expected_valid)begin
                if(word_index!==emitted_word || out_first!==(emitted_word==0) || out_last!==(emitted_word==emitted_total-1))$fatal(1,"COMPACT_FAIL output metadata word=%0d",emitted_word);
                for(lane=0;lane<16;lane=lane+1)begin
                    nn=emitted_word*16+lane;
                    phase_value=poly(pmodel[emitted_profile][0],pmodel[emitted_profile][1],pmodel[emitted_profile][2],pmodel[emitted_profile][3],nn);
                    phase_value=(phase_value+64'h8000000)&64'h0fffffffffffffff; expected_phase=phase_value>>28;
                    amp_value=poly(amodel[emitted_profile][0],amodel[emitted_profile][1],amodel[emitted_profile][2],amodel[emitted_profile][3],nn);expected_amp=amp_round(amp_value);
                    if(phase_word[lane*32+:32]!==expected_phase || amplitude_word[lane*16+:16]!==expected_amp)
                        $fatal(1,"COMPACT_FAIL polynomial p=%0d word=%0d lane=%0d phase=%h/%h amp=%h/%h",emitted_profile,emitted_word,lane,phase_word[lane*32+:32],expected_phase,amplitude_word[lane*16+:16],expected_amp);
                    if(hot_suite)hot_values=hot_values+2;
                    else if(quality_mode)quality_values=quality_values+2;
                    else checks=checks+2;
                end
                if(hot_suite)begin hot_words=hot_words+1;if(out_first)hot_starts=hot_starts+1;if(out_last)hot_lasts=hot_lasts+1;end
                else if(quality_mode)quality_words=quality_words+1;
                else begin words=words+1;if(out_first)starts=starts+1;if(out_last)lasts=lasts+1;end
            end
        end
    end
    task automatic reset_core(input bit short_mode);
        begin
            checking=0;@(negedge wave_clk);resetn=0;agile_layout=short_mode;quality_mode=0;expected_pipe=0;ref_active=0;
            cold_wr=0;meta_wr=0;verify_rd=0;compact_wr=0;compact_verify=0;start=0;stop=0;ce=1;prepare=0;commit_prepared=0;
            repeat(4)@(negedge wave_clk);resetn=1;repeat(3)@(negedge wave_clk);
        end
    endtask
    task automatic write_segment(input integer p,s,first_word,length);
        reg [63:0] ph[0:3],am[0:3],w1,w2,w3,aw1,aw2,aw3,sample;
        reg [543:0] wanted;reg [383:0] wanted_head;
        integer l;
        begin
            sample=first_word*16;
            ph[0]=poly(pmodel[p][0],pmodel[p][1],pmodel[p][2],pmodel[p][3],sample)&64'h0fffffffffffffff;
            ph[1]=pmodel[p][1]+sample*pmodel[p][2]+choose2(sample)*pmodel[p][3];ph[2]=pmodel[p][2]+sample*pmodel[p][3];ph[3]=pmodel[p][3];
            am[0]=poly(amodel[p][0],amodel[p][1],amodel[p][2],amodel[p][3],sample);
            am[1]=amodel[p][1]+sample*amodel[p][2]+choose2(sample)*amodel[p][3];am[2]=amodel[p][2]+sample*amodel[p][3];am[3]=amodel[p][3];
            wanted={32'(length),am[3],am[2],am[1],am[0],ph[3],ph[2],ph[1],ph[0]};
            @(negedge wave_clk);compact_addr=(p<<11)|s;compact_data=wanted;compact_wr=1;
            @(negedge wave_clk);compact_wr=0;compact_verify_addr=compact_addr;compact_verify=1;
            @(negedge wave_clk);compact_verify=0;
            wait(compact_verify_valid);#0.10;if(compact_verify_data!==wanted)$fatal(1,"COMPACT_FAIL compact readback p%0d s%0d",p,s);reads=reads+1;
            @(negedge wave_clk);
            if(s<3)begin
                w3=ph[3]*4096;aw3=am[3]*4096;
                meta_data={32'(length),aw3,w3};meta_addr=(p<<11)|s;
                for(l=0;l<16;l=l+1)begin
                    w1=16*ph[1]+120*ph[2]+560*ph[3]+l*(16*ph[2]+120*ph[3])+choose2(l)*16*ph[3];
                    w2=256*ph[2]+3840*ph[3]+l*256*ph[3];
                    aw1=16*am[1]+120*am[2]+560*am[3]+l*(16*am[2]+120*am[3])+choose2(l)*16*am[3];
                    aw2=256*am[2]+3840*am[3]+l*256*am[3];
                    wanted_head={aw2,aw1,poly(am[0],am[1],am[2],am[3],l),w2,w1,poly(ph[0],ph[1],ph[2],ph[3],l)};
                    @(negedge wave_clk);cold_addr=meta_addr;cold_lane=l;cold_data=wanted_head;cold_wr=1;meta_wr=l==15;
                    @(negedge wave_clk);cold_wr=0;meta_wr=0;verify_addr=cold_addr;verify_lane=l;verify_rd=1;
                    @(negedge wave_clk);verify_rd=0;
                    wait(verify_valid);#0.10;
                    if(!verify_valid || verify_data!==wanted_head || (l==15 && verify_meta!==meta_data))$fatal(1,"COMPACT_FAIL startup readback p%0d s%0d l%0d",p,s,l);
                    reads=reads+1;
                end
            end
        end
    endtask
    task automatic prepare_heads(input integer p);
        integer waited;
        begin
            @(negedge wave_clk);prepare_profile=p;prepare=1;
            @(negedge wave_clk);prepare=0;waited=0;
            while(!prepare_done && waited<60)begin @(negedge wave_clk);waited=waited+1;end
            if(!prepare_done || !prepared_valid || fault)$fatal(1,"COMPACT_FAIL hot preparation p=%0d cycles=%0d",p,waited);
            if(waited>max_hot_prepare)max_hot_prepare=waited;
        end
    endtask
    task automatic launch_and_check(input integer p,segments,length);
        begin
            prepare_heads(p);
            @(negedge wave_clk);profile_index=p;segment_count=segments;total_words=length;
            if(!profile_ready[p])$fatal(1,"COMPACT_FAIL profile not ready");checking=1;ref_active=0;start=1;commit_prepared=1;
            @(negedge wave_clk);start=0;commit_prepared=0;
            wait(!ref_active && !active && expected_pipe==0 && !out_valid);@(negedge wave_clk);checking=0;
        end
    endtask
    integer p,s,base,len;
    initial begin
        if(dut.LOCAL_START_COPIES!=1)
            $fatal(1,"COMPACT_FAIL production local START branch not selected");
        for(p=0;p<3;p=p+1)begin
            pmodel[p][0]=64'h001234567890abcd+p;
            pmodel[p][1]=64'h0123456789abcdef+p*17;
            pmodel[p][2]=p==1?-64'sd1000000:64'd1000000+p;
            pmodel[p][3]=p==2?-64'sd23:64'd23;
            amodel[p][0]=64'h0800000000000000-p*64'h0100000000000000;amodel[p][1]=0;amodel[p][2]=0;amodel[p][3]=0;
        end
        reset_core(0);base=0;
        for(s=0;s<2048;s=s+1)begin len=s==2047?1441:97;write_segment(0,s,base,len);base=base+len;end
        if(base!=200000)$fatal(1,"COMPACT_FAIL long total");launch_and_check(0,2048,200000);
        reset_core(1);
        for(p=0;p<3;p=p+1)begin
            base=0;for(s=0;s<32;s=s+1)begin write_segment(p,s,base,40);base=base+40;end
        end
        for(p=0;p<3;p=p+1)launch_and_check(p,32,1280);
        // Warm cache permits a short, late guard when earlier segment has time.
        reset_core(0);base=0;
        for(s=0;s<5;s=s+1)begin len=(s==3)?1:100;write_segment(0,s,base,len);base=base+len;end
        launch_and_check(0,5,401);
        // A real unsupported preparation deadline must report underflow.
        reset_core(0);for(s=0;s<4;s=s+1)write_segment(0,s,s,1);
        prepare_heads(0);
        @(negedge wave_clk);profile_index=0;segment_count=4;total_words=4;start=1;commit_prepared=1;
        @(negedge wave_clk);start=0;commit_prepared=0;repeat(8)@(negedge wave_clk);
        if(!fault || !underflow)$fatal(1,"COMPACT_FAIL missing deadline did not fault");negative_cases=negative_cases+1;
        // A missing descriptor must also fail the registered presence lookup
        // with ample time left in the current segment.
        reset_core(0);for(s=0;s<3;s=s+1)write_segment(0,s,s*48,48);
        prepare_heads(0);
        @(negedge wave_clk);profile_index=0;segment_count=4;total_words=192;start=1;commit_prepared=1;
        @(negedge wave_clk);start=0;commit_prepared=0;repeat(12)@(negedge wave_clk);
        if(!fault || !underflow || active)$fatal(1,"COMPACT_FAIL missing cold descriptor was consumed");
        negative_cases=negative_cases+1;
        reset_core(1);@(negedge wave_clk);compact_wr=1;compact_addr=(2<<11)|32;
        @(negedge wave_clk);compact_wr=0;repeat(4)@(negedge wave_clk);if(!fault)$fatal(1,"COMPACT_FAIL illegal agile pool accepted");negative_cases=negative_cases+1;
        reset_core(0);@(negedge wave_clk);start=1;profile_index=0;segment_count=1;total_words=1;
        @(negedge wave_clk);start=0;repeat(4)@(negedge wave_clk);if(!fault)$fatal(1,"COMPACT_FAIL unprepared trigger accepted");negative_cases=negative_cases+1;
        // Active heads survive ARM preparation of another profile and the
        // next PRI. A simultaneous commit/start atomically consumes the new
        // buffer. Profiles 1/2 intentionally upload only two/one heads.
        hot_suite=1;reset_core(1);
        for(s=0;s<3;s=s+1)write_segment(0,s,s*80,80);
        for(s=0;s<2;s=s+1)write_segment(1,s,s*80,80);
        write_segment(2,0,0,160);
        prepare_heads(0);
        @(negedge wave_clk);profile_index=0;segment_count=3;total_words=240;checking=1;ref_active=0;commit_prepared=1;start=1;
        @(negedge wave_clk);commit_prepared=0;start=0;
        wait(ref_word>=20);prepare_heads(1);
        if(dut.hot_profile[dut.active_buffer]!=0)$fatal(1,"COMPACT_FAIL preparation replaced active profile");
        wait(!ref_active && !active && expected_pipe==0 && !out_valid);
        // PRI reuses the committed profile even while another profile is ready.
        @(negedge wave_clk);start=1;
        @(negedge wave_clk);start=0;
        wait(!ref_active && !active && expected_pipe==0 && !out_valid);hot_cases=hot_cases+1;
        @(negedge wave_clk);profile_index=1;segment_count=2;total_words=160;start=1;commit_prepared=1;
        @(negedge wave_clk);start=0;commit_prepared=0;
        wait(ref_word>=20);prepare_heads(2);
        wait(!ref_active && !active && expected_pipe==0 && !out_valid);hot_cases=hot_cases+1;
        @(negedge wave_clk);profile_index=2;segment_count=1;total_words=160;start=1;commit_prepared=1;
        @(negedge wave_clk);start=0;commit_prepared=0;
        wait(!ref_active && !active && expected_pipe==0 && !out_valid);@(negedge wave_clk);checking=0;hot_cases=hot_cases+1;
        // Reusing an already prepared buffer returns DONE without reloading.
        prepare_heads(1);if(dut.prepare_busy)$fatal(1,"COMPACT_FAIL inactive cache hit reread");
        prepare_heads(2);if(dut.prepare_busy)$fatal(1,"COMPACT_FAIL active cache hit reread");hot_cases=hot_cases+1;
        // A new cold write invalidates both cached identities; no stale commit.
        @(negedge wave_clk);compact_wr=1;compact_addr=0;compact_data={32'd80,512'd0};
        @(negedge wave_clk);compact_wr=0;
        if(prepared_valid || dut.hot_valid!=0)$fatal(1,"COMPACT_FAIL cold mutation retained hot cache");
        commit_prepared=1;@(negedge wave_clk);commit_prepared=0;repeat(4)@(negedge wave_clk);
        if(!fault)$fatal(1,"COMPACT_FAIL invalid commit accepted");hot_cases=hot_cases+1;
        // A committed profile cannot be started with another profile ID.
        reset_core(1);write_segment(0,0,0,4);write_segment(1,0,0,4);prepare_heads(0);
        @(negedge wave_clk);commit_prepared=1;profile_index=1;segment_count=1;total_words=4;start=1;
        @(negedge wave_clk);commit_prepared=0;start=0;repeat(4)@(negedge wave_clk);
        if(!fault)$fatal(1,"COMPACT_FAIL wrong active profile accepted");hot_cases=hot_cases+1;
        // Reset cancels an in-flight preparer and all cache identities.
        reset_core(1);write_segment(0,0,0,4);
        @(negedge wave_clk);prepare_profile=0;prepare=1;
        @(negedge wave_clk);prepare=0;repeat(10)@(negedge wave_clk);resetn=0;
        repeat(3)@(negedge wave_clk);resetn=1;repeat(3)@(negedge wave_clk);
        if(prepared_valid || prepare_done || dut.prepare_busy || dut.hot_valid!=0)$fatal(1,"COMPACT_FAIL reset retained preparation");hot_cases=hot_cases+1;
        if(hot_words!=800 || hot_values!=25600 || hot_starts!=4 || hot_lasts!=4 || hot_cases!=7)
            $fatal(1,"COMPACT_FAIL hot suite coverage words=%0d values=%0d starts=%0d lasts=%0d cases=%0d",hot_words,hot_values,hot_starts,hot_lasts,hot_cases);
        $display("V108_COMPACT_HOT_BUFFER_PASS cases=%0d words=%0d values=%0d starts=%0d lasts=%0d max_prepare_cycles=%0d",hot_cases,hot_words,hot_values,hot_starts,hot_lasts,max_hot_prepare);
        hot_suite=0;
        // A single QUALITY envelope instance retains full cubic weights.
        reset_core(0);quality_mode=1;
        amodel[0][0]=64'h0200000000000000;amodel[0][1]=64'd1000000000;
        amodel[0][2]=64'd123;amodel[0][3]=64'd17;
        for(s=0;s<8;s=s+1)write_segment(0,s,s*100,100);
        launch_and_check(0,8,800);
        if(quality_words!=800 || quality_values!=25600)$fatal(1,"COMPACT_FAIL QUALITY coverage");
        $display("V108_COMPACT_QUALITY_PASS words=%0d values=%0d envelope_instances=1 extra_word_latency=3",quality_words,quality_values);
        // Ordinary profiles reject dynamic envelope coefficients while cold.
        reset_core(0);
        @(negedge wave_clk);compact_wr=1;compact_addr=0;
        compact_data={32'd4,64'd0,64'd0,64'd1,64'h0800000000000000,256'd0};
        @(negedge wave_clk);compact_wr=0;repeat(5)@(negedge wave_clk);
        if(!fault || active || out_valid)$fatal(1,"COMPACT_FAIL dynamic demo amplitude accepted");fault_cases++;
        // A runtime CE stall stops valid output and stays faulted until STOP
        // and a new preload. The three already captured good words may retire.
        reset_core(0);amodel[0][0]=64'h0800000000000000;
        amodel[0][1]=0;amodel[0][2]=0;amodel[0][3]=0;
        write_segment(0,0,0,32);prepare_heads(0);
        @(negedge wave_clk);profile_index=0;segment_count=1;total_words=32;start=1;commit_prepared=1;
        @(negedge wave_clk);start=0;commit_prepared=0;repeat(8)@(negedge wave_clk);ce=0;
        repeat(4)@(negedge wave_clk);
        if(!fault || !underflow || active || out_valid)$fatal(1,"COMPACT_FAIL CE stall not latched");
        ce=1;repeat(5)@(negedge wave_clk);if(out_valid || !fault)$fatal(1,"COMPACT_FAIL CE resumed after fault");fault_cases++;
        // STOP flushes all in-flight valid tags immediately. Concurrent raw
        // local START may overwrite payload, but strict metadata rejects it.
        reset_core(0);write_segment(0,0,0,32);prepare_heads(0);
        @(negedge wave_clk);profile_index=0;segment_count=1;total_words=32;start=1;commit_prepared=1;
        @(negedge wave_clk);start=0;commit_prepared=0;repeat(6)@(negedge wave_clk);stop=1;start=1;
        @(negedge wave_clk);if(active || out_valid || fault)$fatal(1,"COMPACT_FAIL STOP edge");stop=0;start=0;
        repeat(6)begin @(negedge wave_clk);if(out_valid || fault)$fatal(1,"COMPACT_FAIL STOP leaked pipeline");end
        fault_cases++;
        // A QUALITY envelope crosses unity in word 8. Words 0..7 remain
        // exact; the bad word and all speculative later words must be absent.
        reset_core(0);quality_mode=1;
        amodel[0][0]=64'h1000000000000000-(64'd128<<44);amodel[0][1]=64'd1<<44;
        amodel[0][2]=0;amodel[0][3]=0;
        write_segment(0,0,0,16);prepare_heads(0);
        @(negedge wave_clk);profile_index=0;segment_count=1;total_words=16;start=1;commit_prepared=1;
        @(negedge wave_clk);start=0;commit_prepared=0;quarantined_words=0;
        repeat(24)begin
            @(negedge wave_clk);
            if(out_valid)begin
                if(word_index!=quarantined_words || word_index>=8)$fatal(1,"COMPACT_FAIL bad envelope escaped quarantine");
                for(integer qlane=0;qlane<16;qlane=qlane+1)begin
                    if(amplitude_word[qlane*16+:16]!==amp_round(poly(amodel[0][0],amodel[0][1],0,0,word_index*16+qlane)))
                        $fatal(1,"COMPACT_FAIL quarantine changed valid envelope");
                end
                quarantined_words++;
            end
        end
        if(quarantined_words!=8 || !fault || underflow || active || out_valid)$fatal(1,"COMPACT_FAIL envelope fault alignment");
        fault_cases++;
        // START during a non-final active word is illegal. Raw payload may
        // reload speculatively, but accepted control must continue unchanged
        // until the error reaches the quarantine exit. All earlier captured
        // words must retire once, in order, with their absolute old phase.
        reset_core(0);amodel[0][0]=64'h0800000000000000;
        amodel[0][1]=0;amodel[0][2]=0;amodel[0][3]=0;
        write_segment(0,0,0,32);prepare_heads(0);
        @(negedge wave_clk);profile_index=0;segment_count=1;total_words=32;start=1;commit_prepared=1;
        @(negedge wave_clk);start=0;commit_prepared=0;
        invalid_start_good_words=0;invalid_start_word=-1;
        for(invalid_start_cycle=0;invalid_start_cycle<24;invalid_start_cycle++)begin
            @(negedge wave_clk);
            if(out_valid)begin
                if(word_index!=invalid_start_good_words ||
                   (invalid_start_word>=0 && word_index>=invalid_start_word))
                    $fatal(1,"COMPACT_FAIL illegal START published bad/out-of-order word");
                for(integer ilane=0;ilane<16;ilane=ilane+1)begin
                    phase_value=poly(pmodel[0][0],pmodel[0][1],pmodel[0][2],pmodel[0][3],word_index*16+ilane);
                    phase_value=(phase_value+64'h8000000)&64'h0fffffffffffffff;
                    if(phase_word[ilane*32+:32]!==32'(phase_value>>28) || amplitude_word[ilane*16+:16]!==16'h8000)
                        $fatal(1,"COMPACT_FAIL illegal START changed earlier captured word");
                end
                invalid_start_good_words++;
            end
            if(invalid_start_cycle==8)begin
                invalid_start_word=dut.current_word;
                if(invalid_start_word<=3 || !active)$fatal(1,"COMPACT_FAIL illegal START coverage setup");
                start=1;
            end else begin
                start=0;
                if(invalid_start_cycle==9 && dut.current_word!=invalid_start_word+1)
                    $fatal(1,"COMPACT_FAIL rejected START reset accepted execution counter");
            end
        end
        if(invalid_start_good_words!=invalid_start_word || !fault || underflow || active || out_valid)
            $fatal(1,"COMPACT_FAIL illegal START quarantine missing old word or fault");
        fault_cases++;
        $display("V108_COMPACT_ILLEGAL_START_PASS good_words=%0d rejected_word=%0d control_restart=0 extra_word_latency=3",invalid_start_good_words,invalid_start_word);
        if(fault_cases!=5)$fatal(1,"COMPACT_FAIL fault coverage");
        $display("V108_COMPACT_FAULT_PIPELINE_PASS cases=%0d good_words_before_amplitude_fault=%0d extra_word_latency=3",fault_cases,quarantined_words);
        if(max_prefetch>16)$fatal(1,"COMPACT_FAIL preparation exceeds compiler budget %0d",max_prefetch);
        $display("V108_COMPACT_PHASE_PASS words=%0d values=%0d reads=%0d starts=%0d lasts=%0d negatives=%0d max_prefetch_cycles=%0d long_words=200000 pool_rows=2048 agile_profiles=3",words,checks,reads,starts,lasts,negative_cases,max_prefetch);
        if(rejected_local_starts!=3)
            $fatal(1,"COMPACT_FAIL local START rejection coverage %0d",rejected_local_starts);
        $display("V108_COMPACT_LOCAL_START_PASS copies=32 parameter=1 rejected_starts=%0d raw_scalar_tie=1",rejected_local_starts);
        $finish;
    end
    initial begin #1000000;$fatal(1,"COMPACT_FAIL watchdog");end
endmodule
