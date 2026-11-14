`timescale 1ns/1ps
module tb_hop_random;
 reg clk=0;always #1.25 clk=~clk;
 reg resetn=0,stop=0,fault_in=0,trig=0,cv=0;
 reg [1023:0] cmd=0;
 wire done,sealed,running,ready,valid,first,fault,path,random_mode,has_current;
 wire [31:0] status,wi,accepted,rejected,eid,rs,configured_seed;
 wire [7:0] si,pi;wire [8:0] pc,sl;
 wire [15:0] gain;wire [511:0] phases;wire [63:0] tc,cycles;
 cw_hop_controller dut(.clk(clk),.resetn(resetn),.stop(stop),.fault_in(fault_in),.trigger_edge(trig),
 .output_ack(first),.cmd_valid(cv),.command(cmd),.cmd_done(done),.cmd_status(status),.sealed(sealed),.running(running),
 .ready(ready),.valid(valid),.first(first),.fault(fault),.path(path),.gain(gain),.phases(phases),
 .word_index(wi),.accepted(accepted),.rejected(rejected),.event_id(eid),.sequence_index(si),.point_index(pi),
 .trigger_cycle(tc),.cycles(cycles),.random_mode(random_mode),.has_current(has_current),.point_count(pc),.sequence_length(sl),.random_seed(configured_seed),.rng_state(rs));
 task check(input bit ok,input string message);if(!ok)$fatal(1,"CW256_FAIL %s",message);endtask
 task command(input integer op,a,b,c,d,input integer result);
  @(negedge clk);cmd=0;cmd[31:0]=op;cmd[63:32]=a;cmd[95:64]=b;cmd[127:96]=c;cmd[159:128]=d;
  if(op==33)begin cmd[255:224]=30000+a*31;cmd[219:160]=60'h123456789abcde+a*60'h100000000;end
  cv=1;@(negedge clk);cv=0;check(done && status==result,"command result");
 endtask
 task trigger;
  @(negedge clk);trig=1;@(negedge clk);trig=0;
 endtask
 task halt;
  @(negedge clk);stop=1;@(negedge clk);stop=0;check(!valid && !running && !ready,"STOP clears output and arming");
 endtask
 task load(input integer count,input bit is_random,input reg[31:0] initial_seed);
  command(32,is_random?0:256,count,is_random,initial_seed,0);
  for(integer t=0;t<count;t++)command(33,t,t%2,t+1,0,0);
  if(!is_random)for(integer t=0;t<256;t++)command(34,t,count-1-(t%count),0,0,0);
  command(35,0,0,0,0,0);check(sealed,"complete load sealed");
  command(36,0,0,0,0,0);wait(ready);repeat(5)@(negedge clk);
  check(running && !valid && !has_current && accepted==0,"START waits silently");
 endtask
 reg [39:0] expected[0:1001999];
 integer sizes[0:8],counts[0:8];reg [31:0] initial_seeds[0:8];integer k,j,l,offset,oldpoint;reg [31:0] held;reg [59:0] phase_before;
 initial begin #400000000;$fatal(1,"CW256_TIMEOUT");end
 initial begin
  $readmemh("random_expected.mem",expected);
  sizes[0]=2;sizes[1]=3;sizes[2]=5;sizes[3]=127;sizes[4]=129;sizes[5]=255;sizes[6]=256;
  sizes[7]=3;sizes[8]=129;counts[7]=1000;counts[8]=1000;
  for(j=0;j<9;j++)initial_seeds[j]=1;initial_seeds[7]=123;initial_seeds[8]=32'hffffffff;
  counts[0]=10000;counts[1]=150000;counts[2]=150000;counts[3]=150000;counts[4]=150000;counts[5]=150000;counts[6]=240000;
  repeat(5)@(negedge clk);resetn=1;
  command(32,1,0,0,1,40);command(32,1,257,0,1,40);command(32,0,1,1,1,40);command(32,0,2,1,0,40);
  command(32,256,256,0,1,0);command(35,0,0,0,0,43);command(33,256,0,1,0,40);command(34,0,256,0,0,40);
  load(1,0,1);trigger();wait(valid);check(pi==0,"one-point sequence");halt();
  load(256,0,1);
  for(k=0;k<258;k++)begin
   wait(ready && !dut.await_output && dut.drain==0);trigger();
   check(pi==255-(k%256) && si==k%256,"256-point reverse sequence and wrap");
   trigger();check(rejected==k+1,"busy rejected");wait(valid);@(negedge clk);
   check(path==pi%2 && gain==30000+pi*31,"selected point payload");
   check(dut.phase_lane[0]==60'h123456789abcde+pi*60'h100000000,"per-point initial phase unpacked correctly");
   for(l=0;l<16;l++)check(dut.phase_lane[l]==dut.phase_lane[0]+(pi+1)*l,"16 lanes seeded from selected point");
  end
  // Every valid word advances the exact Q60 recurrence, including long hold.
  // >500us hold without automatic PRI wrap.
  for(k=0;k<210000;k++)begin
   phase_before=dut.phase_lane[0];@(negedge clk);check(valid && !fault && dut.phase_lane[0]==phase_before+dut.active_word_step,"continuous phase recurrence");
  end
  halt();offset=0;
  for(j=0;j<9;j++)begin
   load(sizes[j],1,initial_seeds[j]);oldpoint=-1;
   for(k=0;k<counts[j];k++)begin
    wait(ready && !dut.await_output && dut.drain==0);trigger();
    check(pi==expected[offset+k][7:0] && rs==expected[offset+k][39:8],"independent Python random oracle");
    check(pi<sizes[j] && pi!=oldpoint,"random range and no adjacent repeat");oldpoint=pi;
    if(k<8)begin held=rs;trigger();check(rs==held,"rejected trigger does not commit RNG");end
    wait(valid);@(negedge clk);
   end
   $display("CW256_RANDOM_CASE_PASS points=%0d hops=%0d",sizes[j],counts[j]);
   offset=offset+counts[j];halt();
  end
  // Restart resets the seed and first draw, independent of prior trigger rate.
  load(2,1,1);trigger();check({rs,pi}==expected[0],"seed restart reproduces first point");
  fault_in=1;@(negedge clk);check(!valid && !running && fault && !sealed,"fault clears output and seal");fault_in=0;
  command(36,0,0,0,0,43);halt();load(2,1,1);halt();
  $display("CW256_PASS points=256 sequence_wrap=1 random_hops=1002000 busy_nonconsume=1 seed_restart=1 fault_reload=1");$finish;
 end
endmodule
