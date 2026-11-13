`timescale 1ns/1ps
module tb_engine_bounds_audit;
 reg clk=0;always #1.25 clk=~clk;
 reg resetn=0,physical_resetn=0,cmd_valid=0;reg [1023:0] command=0;
 wire cmd_done;wire [2047:0] reply,sink_data;wire [7:0] sink_valid,quality_ready;wire [191:0] debug_trace;
 waveform_engine dut(.clk(clk),.resetn(resetn),.physical_resetn(physical_resetn),.cmd_valid(cmd_valid),.command(command),.cmd_done(cmd_done),.reply(reply),.base_fault(1'b0),.correction_fault(1'b0),.trigger_in(1'b0),.quality_data(2048'b0),.quality_valid(8'b0),.quality_running(1'b0),.quality_safe_idle(1'b1),.quality_ready(quality_ready),.sink_ready(8'hff),.sink_data(sink_data),.sink_valid(sink_valid),.debug_trace(debug_trace));
 task send(input integer expected);integer guard;begin
  @(negedge clk);cmd_valid=1;@(negedge clk);cmd_valid=0;guard=0;
  while(!cmd_done)begin @(negedge clk);if(guard++>500)$fatal(1,"command timeout");end
  if(reply[31*32+:32]!==expected)$fatal(1,"bounds opcode=%0d rc=%0d expected=%0d enable=%h packed=%h start=%h",command[31:0],reply[31*32+:32],expected,command[7*32+:32],command[8*32+:32],command[5*32+:32]);
 end endtask
 task slot;begin command=0;command[31:0]=12;command[2*32+:32]=20;command[3*32+:32]=10;command[4*32+:32]=11;command[7*32+:32]=3;command[8*32+:32]=32'h10100000;end endtask
 initial begin
  repeat(8)@(negedge clk);resetn=1;physical_resetn=1;repeat(40)@(negedge clk);
  command=0;command[31:0]=2;command[1*32+:32]=1;command[2*32+:32]=1;command[4*32+:32]=3;send(0);repeat(20)@(negedge clk);
  for(integer i=0;i<2;i++)begin command=0;command[31:0]=3;command[1*32+:32]=i;command[2*32+:32]=10+i;command[3*32+:32]=10;send(0);end
  slot();send(0);
  slot();command[7*32+:32]=0;send(35);
  slot();command[7*32+:32]=4;send(35);
  slot();command[8*32+:32]=32'h10110000;send(35);
  slot();command[8*32+:32]=32'h10000000;send(35);
  slot();command[8*32+:32]=32'h10100010;send(35);
  slot();command[5*32+:32]=11;send(35);
  slot();command[5*32+:32]=32'hffffffff;send(35);
  slot();command[5*32+:32]=10;send(0);
  slot();command[5*32+:32]=10;command[8*32+:32]=32'h10100001;send(35);
  slot();command[5*32+:32]=10;command[8*32+:32]=32'h1001000f;send(0);
  slot();command[7*32+:32]=2;command[5*32+:32]=32'hffffffff;send(0);
  $display("PASS tb_engine_bounds_audit legal boundary, enable, tail, reserved bits, PRI overflow");$finish;
 end
 initial begin #100000;$fatal(1,"timeout");end
endmodule
