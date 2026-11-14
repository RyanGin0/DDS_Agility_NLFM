`timescale 1ns/1ps
module tb_dac_stream_fanout_audit;
 reg clk=0;always #5 clk=~clk;
 reg resetn=0,sync_clear=0;reg [511:0] source_data=0;reg [2047:0] source_tile_data=0;
 reg [1:0] source_valid=0;reg [129:0] source_meta=0;reg [31:0] source_zero=0,source_gate=0;reg [7:0] sink_ready=255;
 wire [2047:0] sink_data;wire [7:0] sink_valid;wire [129:0] sink_meta;wire step_ce,busy,word_complete,tail_complete,fault;
 dac_stream_fanout #(.LOCAL_SOURCE_ZERO(1),.TILE0_TRIGGER(1)) dut(.*);
 task tick;begin @(posedge clk);#1;end endtask
 initial begin
  repeat(2)tick();@(negedge clk);resetn=1;repeat(3)tick();
  @(negedge clk);source_valid=3;source_meta=3;source_data={16{32'h12345678}};source_gate=32'h5555aaaa;tick();
  if(sink_valid!==255 || sink_meta!==3 || !word_complete || !busy)$fatal(1,"capture/meta");
  for(integer i=0;i<32;i++)if(sink_data[i*16+:16] !== (source_gate[i]?16'h4000:16'h0000))$fatal(1,"trigger lane");
  if(sink_data[512+:512]!==source_data || sink_data[1024+:512]!==source_data || sink_data[1536+:512]!==source_data)$fatal(1,"RF mirror");
  @(negedge clk);source_zero[8]=1;tick();if(sink_data[512+:64]!==0)$fatal(1,"local zero");
  @(negedge clk);sink_ready[7]=0;tick();if(!fault || sink_valid!==0 || sink_data!==0 || step_ce)$fatal(1,"stall must fault/zero");
  @(negedge clk);sink_ready=255;repeat(2)tick();if(!fault || sink_valid!==0)$fatal(1,"fault sticky");
  @(negedge clk);sync_clear=1;source_valid=0;source_meta=0;repeat(3)tick();
  @(negedge clk);sync_clear=0;repeat(3)tick();if(fault || sink_valid!==0 || sink_data!==0 || !step_ce)$fatal(1,"clear");
  $display("PASS tb_dac_stream_fanout_audit mirrors gates zero stall quarantine");$finish;
 end
 initial begin #10000;$fatal(1,"timeout");end
endmodule
