`timescale 1ns/1ps
module tb_support_modules_audit;
 reg clk=0; always #5 clk=~clk;
 reg resetn=0; reg [191:0] trace=0; reg pad0=0,pad1=0;
 wire trig,o0,t0,o1,t1;
 rf_trigger_gpio_adapter dut(.clk(clk),.resetn(resetn),.debug_trace(trace),.trigger_sample(trig),.pad0_i(pad0),.pad1_i(pad1),.pad0_o(o0),.pad0_t(t0),.pad1_o(o1),.pad1_t(t1));
 reg [9:0] async_status=0;
 wire [9:0] status; wire [15:0] hb,sr; wire [7:0] sticky; wire [49:0] debug_bus;
 system_status_monitor monitor(.clk100(clk),.resetn(resetn),.clk_wiz_locked_async(async_status[0]),.heartbeat_async(async_status[1]),.da_resetn_async(async_status[2]),.dac3_pll_lock_async(async_status[3]),.dac3_powerup_async(async_status[4]),.dac3_status_async(async_status[8:5]),.sysref_dac_async(async_status[9]),.dbg_status(status),.dbg_heartbeat_edges(hb),.dbg_sysref_edges(sr),.dbg_sticky(sticky));
 supervisor_debug_signals packing(.dbg_status(status),.dbg_heartbeat_edges(hb),.dbg_sysref_edges(sr),.dbg_sticky(sticky),.dbg_bus(debug_bus));
 task tick; begin @(posedge clk); #1; end endtask
 initial begin
  repeat(2)tick();
  if(o1!==0 || hb!==0 || sr!==0) $fatal(1,"reset");
  if({o0,t0,t1}!==3'b010) $fatal(1,"GPIO direction");
  pad0=1; #1; if(trig!==1) $fatal(1,"raw trigger routing"); pad0=0;
  @(negedge clk);resetn=1; repeat(5)tick();
  @(negedge clk);trace[190]=1;tick();if(o1!==1)$fatal(1,"RF envelope rise");
  @(negedge clk);trace[190]=0;tick();if(o1!==0)$fatal(1,"RF envelope stretched");
  @(negedge clk);async_status=10'h3ff;
  tick();if(status!==0)$fatal(1,"synchronizer first stage leaked");
  tick();if(status!==10'h3ff)$fatal(1,"synchronizer latency");
  tick();if(hb!==1 || sr!==1 || sticky!==8'h3f)$fatal(1,"status edge/sticky");
  repeat(3)tick();if(hb!==1 || sr!==1)$fatal(1,"level double-count");
  @(negedge clk);async_status=0;repeat(3)tick();
  if(hb!==2 || sr!==1 || sticky!==8'h3f)$fatal(1,"fall/sticky");
  if(debug_bus!=={sticky,sr,hb,status})$fatal(1,"debug concatenation");
  #2;resetn=0;#1;if(o1!==0 || status!==0 || sticky!==0)$fatal(1,"asynchronous reset");
  $display("PASS tb_support_modules_audit: rf_envelope_gpio rf_trigger_gpio_adapter system_status_monitor supervisor_debug_signals");$finish;
 end
 initial begin #10000;$fatal(1,"timeout");end
endmodule
