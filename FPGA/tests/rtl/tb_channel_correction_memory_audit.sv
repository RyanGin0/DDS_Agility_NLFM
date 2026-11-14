`timescale 1ns/1ps
// Exercise the production LOCAL_COLD_COPIES contract, with real XPM RAMs.
module tb_channel_correction_memory_audit;
 reg clk=0; always #5 clk=~clk;
 reg clear=1,wr_enable=0,rd_enable=0;
 reg [15:0] wr_address=0,rd_address=0,cold_address=0;
 reg [31:0] wr_data=0;
 reg [15:0] runtime_enable_local=16'hffff,cold_read_local=0;
 wire [31:0] rd_data;wire rd_valid;
 channel_correction_memory #(.LOCAL_COLD_COPIES(1)) dut(.*);
 reg [31:0] expected[0:4];reg [4:0] expected_valid=0;
 integer checked=0,i;
 function automatic [31:0] pattern(input [15:0] addr);
  pattern=32'hA17E0000 ^ {addr,addr};
 endfunction
 // An input sampled on edge E must emerge just after E+4, five edges
 // including E. Scoreboard also checks every invalid bubble and clear flush.
 always @(posedge clk)begin
  if(clear)expected_valid=0;
  else begin
   for(integer j=4;j>0;j=j-1)begin expected[j]=expected[j-1];expected_valid[j]=expected_valid[j-1];end
   expected_valid[0]=(|cold_read_local) || (rd_enable && runtime_enable_local[0]);
   expected[0]=pattern((|cold_read_local)?cold_address:rd_address);
  end
  #1;
  if(rd_valid !== expected_valid[4])$fatal(1,"valid latency mismatch expected=%b actual=%b",expected_valid[4],rd_valid);
  if(expected_valid[4])begin
   if(rd_data !== expected[4])$fatal(1,"RAM data mismatch expected=%h actual=%h",expected[4],rd_data);
   checked=checked+1;
  end
 end
 task automatic write_word(input [15:0] addr);
  begin
   // Production engine stages address/data before asserting dispatch.
   @(negedge clk);wr_address=addr;wr_data=pattern(addr);
   @(negedge clk);wr_enable=1;
   @(negedge clk);wr_enable=0;
   @(negedge clk);
  end
 endtask
 task automatic read_word(input [15:0] addr,input bit cold);
  begin
   @(negedge clk);rd_address=addr;cold_address=addr;
   rd_enable=!cold;cold_read_local=cold?16'hffff:16'h0000;
  end
 endtask
 initial begin
  repeat(4)@(negedge clk);clear=0;
  // Both endpoints of every 4096-word bank, including 0x0000/0xffff.
  for(i=0;i<16;i=i+1)begin write_word(i*4096);write_word(i*4096+4095);end
  // No gaps: bank group selections and boundary addresses change each cycle.
  for(i=0;i<16;i=i+1)begin read_word(i*4096,0);read_word(i*4096+4095,0);end
  @(negedge clk);rd_enable=0;
  repeat(7)@(negedge clk);
  // Cold read overrides runtime address while runtime tables are disabled.
  runtime_enable_local=0;
  for(i=15;i>=0;i=i-1)begin read_word(i*4096+4095,1);read_word(i*4096,1);end
  @(negedge clk);cold_read_local=0;rd_enable=1;rd_address=16'hffff;
  repeat(7)@(negedge clk); // Disabled runtime produces no valid tokens.
  rd_enable=0;runtime_enable_local=16'hffff;
  // Clear must discard a pending token; RAM contents survive control clear.
  read_word(16'hffff,0);
  @(negedge clk);clear=1;rd_enable=0;
  repeat(2)@(negedge clk);clear=0;
  read_word(16'hffff,0);
  @(negedge clk);rd_enable=0;
  repeat(8)@(negedge clk);
  if(checked!=65)$fatal(1,"expected 65 verified words, got %0d",checked);
  $display("PASS tb_channel_correction_memory_audit: 65 words, 16 banks, boundaries, cold/runtime gating, latency and clear");
  $finish;
 end
 initial begin #100000;$fatal(1,"timeout");end
endmodule
