`timescale 1ns/1ps
module tb_command_decoder_audit;
 reg clk=0;always #5 clk=~clk;
 reg resetn=0,session_ready=0,launch=0;reg [31:0] opcode=0;reg [1023:0] arguments=0;
 wire busy;wire [31:0] result;wire [2047:0] response;wire wave_send;wire [1023:0] wave_command;
 reg wave_received=0,wave_reply_valid=0;reg [2047:0] wave_reply=0;wire wave_reply_ack,base_fault;
 waveform_command_decoder dut(.*);
 task issue(input [31:0] op);begin @(negedge clk);opcode=op;launch=1;@(negedge clk);launch=0;end endtask
 task local_result(input [31:0] rc);integer n;begin n=0;while(busy)begin @(negedge clk);if(n++>150)$fatal(1,"local timeout");end if(result!==rc || response[31*32+:32]!==rc)$fatal(1,"local result");end endtask
 task reply_wave;begin
  wait(wave_send);@(negedge clk);wave_received=1;
  @(negedge clk);if(wave_send)$fatal(1,"send held after receipt");wave_received=0;
  wave_reply=0;wave_reply[100+:32]=32'h12345678;wave_reply[1900+:32]=32'hdeadbeef;wave_reply_valid=1;
  wait(wave_reply_ack);@(negedge clk);wave_reply_valid=0;
  local_result(0);if(response[100+:32]!==32'h12345678 || response[1900+:32]!==32'hdeadbeef)$fatal(1,"snapshot payload");
  @(negedge clk);
 end endtask
 initial begin
  repeat(3)@(negedge clk);resetn=1;session_ready=1;
  arguments=0;issue(3);local_result(41);
  issue(8);local_result(3);issue(14);local_result(3);issue(15);local_result(3);
  arguments=0;arguments[31:0]=1;arguments[63:32]=1;arguments[127:96]=3;arguments[159:128]=16;
  issue(2);wait(wave_send);if(wave_command[31:0]!==2 || wave_command[32+:992]!==arguments[991:0])$fatal(1,"forward payload");reply_wave();
  arguments=0;issue(3);local_result(54);if(!base_fault)$fatal(1,"CRC fault must latch");
  arguments=0;issue(10);reply_wave();if(base_fault)$fatal(1,"clear fault ack");
  // Session loss aborts local command ownership, never fabricates a response.
  arguments=0;issue(9);wait(wave_send);@(negedge clk);session_ready=0;wave_received=1;
  @(negedge clk);if(busy || wave_send || result!==0 || response!==0)$fatal(1,"session abort");
  wave_received=0;session_ready=1;repeat(2)@(negedge clk);issue(3);local_result(41);
  $display("PASS tb_command_decoder_audit forward, snapshot, CRC, retired opcodes and session abort");$finish;
 end
 initial begin #20000;$fatal(1,"timeout");end
endmodule
