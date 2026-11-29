`timescale 1ns/1ps
module tb_general_nlfm #(parameter PRESSURE=1);
 reg clk=0; always #1.25 clk=~clk;
 reg resetn=0, launch=0;
 reg [31:0] opcode=0;
 reg [1023:0] arguments=0;
 wire busy, wave_send, wave_reply_valid, wave_reply_ack, base_fault;
 wire [31:0] result;
 wire [1023:0] wave_command;
 wire [2047:0] response,wave_reply;
 wire [2047:0] sink_data;
 wire [7:0] sink_valid,quality_ready;
 wire [191:0] debug_trace;
 waveform_command_decoder decoder(.clk(clk),.resetn(resetn),.session_ready(resetn),
  .launch(launch),.opcode(opcode),.arguments(arguments),.busy(busy),.result(result),
  .response(response),.wave_send(wave_send),.wave_command(wave_command),
  .wave_received(wave_send),.wave_reply_valid(wave_reply_valid),.wave_reply(wave_reply),
  .wave_reply_ack(wave_reply_ack),.base_fault(base_fault));
 waveform_engine engine(.clk(clk),.resetn(resetn),.physical_resetn(resetn),
  .cmd_valid(wave_send),.command(wave_command),.cmd_done(wave_reply_valid),
  .reply(wave_reply),.base_fault(base_fault),.correction_fault(1'b0),.trigger_in(1'b0),
  .quality_data(2048'b0),.quality_valid(8'b0),.quality_running(1'b0),
  .quality_safe_idle(1'b1),.quality_ready(quality_ready),.sink_ready(8'hff),
  .sink_data(sink_data),.sink_valid(sink_valid),.debug_trace(debug_trace));
 byte unsigned frame[0:586623];
 reg [15:0] expected_mask[0:39999];
 reg [511:0] expected_phase[0:1][0:39999];
 integer file,bytes,words,entries,mask_start,seg_start,lut_start,slot_start;
 reg [15:0] tail_mask;
 integer checked=0, phase_checked=0, output_checked=0, pulses=0;
 string path;

 function automatic [31:0] u32(input integer index);
  return {frame[index+3],frame[index+2],frame[index+1],frame[index]};
 endfunction
 function automatic [59:0] u60(input integer index);
  return {frame[index+7][3:0],frame[index+6],frame[index+5],frame[index+4],u32(index)};
 endfunction
 task build_reference(input integer channel, first_segment, count);
  integer entry, first_word, end_word;
  reg [59:0] phase, frequency, slope, curvature, rounded;
  begin
   for(integer segment=0;segment<count;segment++)begin
    entry=first_segment+88*segment;
    first_word=u32(entry+4);
    end_word=first_word+u32(entry+8);
    phase=u60(entry+12);frequency=u60(entry+20);
    slope=u60(entry+28);curvature=u60(entry+36);
    for(integer word_index=first_word;word_index<end_word;word_index++)
     for(integer lane=0;lane<16;lane++)begin
      rounded=phase+60'd134217728;
      expected_phase[channel][word_index][lane*32+:32]=rounded[59:28];
      phase=phase+frequency;
      frequency=frequency+slope;
      slope=slope+curvature;
     end
   end
  end
 endtask
 task command(input integer code);
  integer ticks;
  begin
   @(negedge clk); opcode=code; launch=1;
   @(negedge clk); launch=0;
   ticks=0;
   while(busy) begin @(negedge clk); if(ticks++>4000)$fatal(1,"command %d timed out",code);end
   if(result!==0)$fatal(1,"command %d returned %d with argument %h",code,result,arguments[31:0]);
   arguments=0;
  end
 endtask
 initial begin
  integer c,profile,offset,count,position,packed_count,slot,word_index,event_index;
  bit owner;
  if(!$value$plusargs("frame=%s",path))path=PRESSURE ? "pressure.bin" : "short.bin";
  file=$fopen(path,"rb");if(!file)$fatal(1,"Open frame");
  for(integer k=0;k<256;k++)frame[k]=$fgetc(file);
  bytes=$fread(frame,file,256,u32(16));$fclose(file);
  if(bytes!=u32(16) || (PRESSURE && (u32(80)!=4096 || u32(208)!=64)))$fatal(1,"Wrong example frame");
  words=u32(268);
  if(words==0 || words>40000)$fatal(1,"Invalid fixture length");
  entries=u32(208);mask_start=256+u32(96)+u32(100);
  seg_start=256+u32(92);lut_start=256+u32(96);slot_start=256+u32(88);
  tail_mask=16'hffff>>(16-u32(slot_start+52));
  owner=0;event_index=0;
  for(word_index=0;word_index<words;word_index++)begin
   if(event_index<entries && u32(mask_start+8*event_index)==word_index)begin
    expected_mask[word_index]=u32(mask_start+8*event_index+4);
    owner=expected_mask[word_index][15];event_index++;
   end else expected_mask[word_index]={16{owner}};
  end
  repeat(12)@(negedge clk); resetn=1;
  repeat(40)@(negedge clk);
  arguments[31:0]=1;arguments[63:32]=1;arguments[95:64]=u32(176);
  arguments[127:96]=3;arguments[159:128]=u32(204);arguments[191:160]=entries;
  command(2);
  for(position=0;position<entries;position++)begin
   arguments[31:0]=position;
   arguments[63:32]=u32(mask_start+8*position);
   arguments[95:64]=u32(mask_start+8*position+4);
   command(26);
  end
  for(c=0;c<2;c++)begin
   profile=256+c*104;
   offset=lut_start+u32(profile+72);count=u32(profile+76);
   for(position=0;position<count;position+=29)begin
    packed_count=count-position<29? count-position:29;
    arguments[31:0]=c;arguments[63:32]=position;arguments[95:64]=packed_count;
    for(integer k=0;k<packed_count;k++)arguments[(3+k)*32+:32]=u32(offset+4*(position+k));
    command(16);
   end
   for(integer k=0;k<26;k++)arguments[k*32+:32]=u32(profile+4*k);
   arguments[26*32+:32]=c;command(3);
   offset=seg_start+88*u32(profile+84);count=u32(profile+88);
   build_reference(c,offset,count);
   for(position=0;position<count;position++)begin
    for(integer k=0;k<22;k++)arguments[k*32+:32]=u32(offset+88*position+4*k);
    command(4);
   end
   arguments[31:0]=c;command(5);
  end
  slot=slot_start;
  arguments[31:0]=u32(slot);arguments[63:32]=u32(slot+4);
  arguments[95:64]=u32(slot+12);arguments[127:96]=u32(slot+24);
  arguments[223:192]=3;
  arguments[255:224]=(u32(slot+52)<<16)|(u32(slot+56)<<24);command(12);
  arguments[31:0]=1;arguments[63:32]=1;arguments[95:64]=u32(176);command(6);
  arguments[31:0]=1;arguments[63:32]=2;arguments[95:64]=1;command(7);
  wait(pulses==2);
  if(checked!=2*words || phase_checked!=2*words || output_checked!=2*words)
   $fatal(1,"Incomplete pressure replay: mask=%d phase=%d DAC=%d",checked,phase_checked,output_checked);
  $display("GENERAL_NLFM_RTL_PASS masks=%0d words=%0d pulses=%0d phase_values=%0d dac_words=%0d",
    entries,checked,pulses,32*phase_checked,output_checked);
  $finish;
 end

 always @(negedge clk)begin
  if(resetn && (base_fault || engine.fault))$fatal(1,"Fault while loading or replaying");
  if(resetn && engine.corrected_valid[0])begin
   reg [15:0] valid_lanes;
   valid_lanes=checked%words==words-1 ? tail_mask : 16'hffff;
   if(!engine.corrected_valid[1] || engine.corrected_index[1]!==engine.corrected_index[0] ||
      engine.corrected_index[0]!==checked%words)
    $fatal(1,"RF channel word missing or misaligned at %d",checked);
   if(engine.g_pipeline[1].current_mask!==(expected_mask[checked%words]&valid_lanes) ||
      engine.g_pipeline[0].current_mask!==((~expected_mask[checked%words])&valid_lanes))
    $fatal(1,"Incorrect sample gating at %d",checked);
   checked++;
  end
  if(resetn && (|engine.shifted_mask[0] || |engine.shifted_mask[1]))begin
   integer word_index;
   word_index=phase_checked%words;
   if(engine.shifted_index!==word_index ||
      engine.shifted_phase[0]!==expected_phase[0][word_index] ||
      engine.shifted_phase[1]!==expected_phase[1][word_index])
    $fatal(1,"Incorrect 32-bit DDS phase at word %d",word_index);
   phase_checked++;
  end
  if(resetn && (|engine.output_mask[0] || |engine.output_mask[1]))begin
   integer word_index;
   reg [15:0] valid_lanes;
   word_index=output_checked%words;
   valid_lanes=word_index==words-1 ? tail_mask : 16'hffff;
   if(engine.output_index!==word_index ||
      engine.output_mask[0]!==((~expected_mask[word_index])&valid_lanes) ||
      engine.output_mask[1]!==(expected_mask[word_index]&valid_lanes))
    $fatal(1,"Incorrect final DAC selection at word %d",word_index);
   for(integer lane=0;lane<16;lane++)
    for(integer channel=0;channel<2;channel++)
     if(!engine.output_mask[channel][lane] &&
        engine.output_samples[channel*256+lane*16+:16]!==16'd0)
      $fatal(1,"Muted lane is nonzero at word %d channel %d lane %d",word_index,channel,lane);
   output_checked++;
   if(output_checked%words==0)pulses++;
  end
 end
 initial begin #8000000;$fatal(1,"General NLFM watchdog");end
endmodule

module tb_general_nlfm_short;
 tb_general_nlfm #(.PRESSURE(0)) test_case();
endmodule
