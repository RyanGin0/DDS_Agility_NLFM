`timescale 1ns/1ps
module tb_clock_domain_session_audit;
 reg aclk=0,wclk=0,ar=0,wr=0,arun=1,wrun=1;
 always #5 if(arun) aclk=~aclk;
 always #1.25 if(wrun) wclk=~wclk;
 wire axi_resetn,wave_resetn,ap,wp;
 clock_domain_session dut(.s_axi_aclk(aclk),.s_axi_aresetn(ar),.wave_clk(wclk),.wave_aresetn(wr),.axi_resetn(axi_resetn),.wave_resetn(wave_resetn),.axi_protocol_ready(ap),.wave_protocol_ready(wp));
 task ready; begin wait(ap && wp);#1;end endtask
 initial begin
  #21; ar=1;wr=1;ready();
  @(negedge aclk);arun=0;
  #2;wr=0;#1;if(ap!==0 || wp!==0)$fatal(1,"remote reset output mask");
  #7;wr=1;#200;if(ap || wp)$fatal(1,"stopped AXI clock lost reset");
  arun=1;ready();
  @(negedge wclk);wrun=0;
  #2;ar=0;#1;if(ap!==0 || wp!==0)$fatal(1,"AXI reset output mask");
  #7;ar=1;#200;if(ap || wp)$fatal(1,"stopped wave clock lost reset");
  wrun=1;ready();
  #3;ar=0;wr=0;#2;if(ap!==0 || wp!==0)$fatal(1,"dual reset");
  #20;ar=1;wr=1;ready();
  $display("PASS tb_clock_domain_session_audit independent resets and stopped clocks");$finish;
 end
 initial begin #10000;$fatal(1,"session handshake timeout");end
endmodule
