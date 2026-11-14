`timescale 1ns/1ps
module tb_physical_clock_audit;
 reg p=0;always #5 p=~p;wire n=~p;
 reg srp=0;wire srn=~srp;wire pl;wire sa,sd;reg ac=0,dc=0;
 always #7 ac=~ac;always #3 dc=~dc;
 rfdc_sysref_bridge dut(.PL_CLK_P(p),.PL_CLK_N(n),.PL_SYSREF_P(srp),.PL_SYSREF_N(srn),.clk_adc(ac),.clk_dac(dc),.user_sysref_adc(sa),.user_sysref_dac(sd),.PL_CLK(pl));
 initial begin
  #200;repeat(8)begin @(posedge p);#1;if(pl!==1)$fatal(1,"differential clock high");@(negedge p);#1;if(pl!==0)$fatal(1,"differential clock low");end
  if(sa!==0 || sd!==0)$fatal(1,"SYSREF low settled");
  srp=1;#50;if(sa!==1 || sd!==1)$fatal(1,"SYSREF high propagation");
  srp=0;#50;if(sa!==0 || sd!==0)$fatal(1,"SYSREF low propagation");
  $display("PASS tb_physical_clock_audit primitive and SYSREF level propagation only; no CDC timing proof");$finish;
 end
 initial begin #10000;$fatal(1,"timeout");end
endmodule
