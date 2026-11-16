`timescale 1ns/1ps
module tb_frequency_hopping;
 reg aclk=0,wclk=0,aresetn=0,wresetn=0;
 always #5 aclk=~aclk;
 always #1.25 wclk=~wclk;
 reg [15:0] awaddr=0,araddr=0;reg [31:0] wdata=0;
 reg [3:0] wstrb=15;reg awvalid=0,wvalid=0,bready=0,arvalid=0,rready=0;
 wire awready,wready,bvalid,arready,rvalid;wire [1:0] bresp,rresp;wire [31:0] rdata;
 reg [7:0] ready=255;
 reg trigger_in=0;
 reg qrun=0,correction_fault=0;wire [7:0] qvalid={8{qrun}};
 reg [2047:0] qdata=0;wire [7:0] qready,valid;wire [2047:0] data;wire [191:0] debug_trace;
 waveform_axi_registers dut(.s_axi_aclk(aclk),.s_axi_aresetn(aresetn),.wave_clk(wclk),.wave_aresetn(wresetn),
 .s_axi_awaddr(awaddr),.s_axi_awprot(3'b0),.s_axi_awvalid(awvalid),.s_axi_awready(awready),
 .s_axi_wdata(wdata),.s_axi_wstrb(wstrb),.s_axi_wvalid(wvalid),.s_axi_wready(wready),
 .s_axi_bresp(bresp),.s_axi_bvalid(bvalid),.s_axi_bready(bready),
 .s_axi_araddr(araddr),.s_axi_arprot(3'b0),.s_axi_arvalid(arvalid),.s_axi_arready(arready),
 .s_axi_rdata(rdata),.s_axi_rresp(rresp),.s_axi_rvalid(rvalid),.s_axi_rready(rready),
 .q00_axis_tdata(qdata[0*256+:256]),.q00_axis_tvalid(qvalid[0]),.q00_axis_tready(qready[0]),
 .m00_axis_tdata(data[0*256+:256]),.m00_axis_tvalid(valid[0]),.m00_axis_tready(ready[0]),
 .q02_axis_tdata(qdata[1*256+:256]),.q02_axis_tvalid(qvalid[1]),.q02_axis_tready(qready[1]),
 .m02_axis_tdata(data[1*256+:256]),.m02_axis_tvalid(valid[1]),.m02_axis_tready(ready[1]),
 .q10_axis_tdata(qdata[2*256+:256]),.q10_axis_tvalid(qvalid[2]),.q10_axis_tready(qready[2]),
 .m10_axis_tdata(data[2*256+:256]),.m10_axis_tvalid(valid[2]),.m10_axis_tready(ready[2]),
 .q12_axis_tdata(qdata[3*256+:256]),.q12_axis_tvalid(qvalid[3]),.q12_axis_tready(qready[3]),
 .m12_axis_tdata(data[3*256+:256]),.m12_axis_tvalid(valid[3]),.m12_axis_tready(ready[3]),
 .q20_axis_tdata(qdata[4*256+:256]),.q20_axis_tvalid(qvalid[4]),.q20_axis_tready(qready[4]),
 .m20_axis_tdata(data[4*256+:256]),.m20_axis_tvalid(valid[4]),.m20_axis_tready(ready[4]),
 .q22_axis_tdata(qdata[5*256+:256]),.q22_axis_tvalid(qvalid[5]),.q22_axis_tready(qready[5]),
 .m22_axis_tdata(data[5*256+:256]),.m22_axis_tvalid(valid[5]),.m22_axis_tready(ready[5]),
 .q30_axis_tdata(qdata[6*256+:256]),.q30_axis_tvalid(qvalid[6]),.q30_axis_tready(qready[6]),
 .m30_axis_tdata(data[6*256+:256]),.m30_axis_tvalid(valid[6]),.m30_axis_tready(ready[6]),
 .q32_axis_tdata(qdata[7*256+:256]),.q32_axis_tvalid(qvalid[7]),.q32_axis_tready(qready[7]),
 .m32_axis_tdata(data[7*256+:256]),.m32_axis_tvalid(valid[7]),.m32_axis_tready(ready[7]),
 .trigger_in(trigger_in),.quality_running(qrun),.quality_safe_idle(!qrun),.correction_fault(correction_fault),.debug_trace(debug_trace));

 reg [31:0] args[0:31],response[0:63];integer commands=0,checks=0;
 task automatic check(input bit good,input string why);begin checks++;if(!good)$fatal(1,"CW_INTEGRATED_FAIL %s",why);end endtask
 task automatic write_axi(input [15:0] address,input [31:0] value);
  integer guard;begin
   @(negedge aclk);awaddr=address;wdata=value;wstrb=15;awvalid=1;wvalid=1;bready=0;
   guard=0;do begin @(posedge aclk);if(guard++>1000)$fatal(1,"V108_LAB_FAIL AXI write");end while(!(awready&&wready));
   @(negedge aclk);awvalid=0;wvalid=0;bready=1;
   guard=0;do begin @(posedge aclk);if(guard++>1000)$fatal(1,"V108_LAB_FAIL AXI B");end while(!bvalid);
   check(bresp===0,"AXI BRESP");@(negedge aclk);bready=0;
  end
 endtask
 task automatic read_axi(input [15:0] address,output [31:0] value);
  integer guard;begin
   @(negedge aclk);araddr=address;arvalid=1;rready=0;
   guard=0;do begin @(posedge aclk);if(guard++>1000)$fatal(1,"V108_LAB_FAIL AXI AR");end while(!arready);
   @(negedge aclk);arvalid=0;rready=1;
   guard=0;do begin @(posedge aclk);if(guard++>1000)$fatal(1,"V108_LAB_FAIL AXI R");end while(!rvalid);
   check(rresp===0,"AXI RRESP");value=rdata;@(negedge aclk);rready=0;
  end
 endtask
 task automatic clear_args;begin for(integer i=0;i<32;i++)args[i]=0;end endtask
 task automatic command(input integer opcode,input integer expected);
  integer guard;reg [31:0] status,rc;begin
   guard=0;read_axi(8,status);
   while(!status[2] || status[0])begin read_axi(8,status);if(guard++>10000)$fatal(1,"V108_LAB_FAIL not ready");end
   for(integer i=0;i<(opcode==33 || opcode==34?8:32);i++)write_axi(16'h100+i*4,args[i]);
   write_axi(16'h010,opcode);commands++;guard=0;read_axi(8,status);
   while(status[0])begin read_axi(8,status);
    if(guard++>300000)$fatal(1,"V108_LAB_FAIL command timeout op=%0d engine=%0d control=%0d",opcode,dut.u_engine.state,dut.u_control.state);
   end
   read_axi(12,rc);check(rc===expected,$sformatf("command=%0d rc=%0d expected=%0d",opcode,rc,expected));
   if(opcode!=33 && opcode!=34)for(integer i=0;i<64;i++)read_axi(16'h200+i*4,response[i]);
  end
 endtask


 integer last_random;integer seq[0:5];reg [59:0] step;integer n,idx;
 reg [31:0] cap,fault_generation;integer markers=0;
 // CW gates follow the selected active RF path continuously, including across
 // sequence switches; first-new ownership remains a once-per-switch event.
 always @(posedge wclk)if(wresetn && dut.wave_ready && dut.u_engine.word_complete && !dut.u_engine.fanout_fault)begin
  for(integer ch=0;ch<2;ch++)
   check(data[ch*256+:256]==={16{dut.u_engine.sink_meta[ch]?16'h4000:16'h0000}},"CW trigger DAC follows its RF envelope");
 end
 always @(negedge wclk)if(wresetn && dut.u_engine.first_boundary_capture_event)begin
  markers++;
  check(dut.u_engine.word_complete && !dut.u_engine.fanout_fault,"marker on real DAC acceptance");
 end
 initial begin #10000000;$fatal(1,"CW_INTEGRATED_TIMEOUT");end
 initial begin
  seq[0]=255;seq[1]=3;seq[2]=128;seq[3]=4;seq[4]=2;seq[5]=0;
  repeat(10)@(negedge aclk);aresetn=1;wresetn=1;repeat(200)@(negedge aclk);
  read_axi(16'h14,cap);check(cap==32'h43575132,"new CW capability");
  clear_args();command(1,0);check(response[18]==1,"safe stopped");
  // The old three-group mode and selectors cannot configure or start RF.
  clear_args();args[0]=1;args[1]=2;args[3]=3;args[4]=16;command(2,49);
  clear_args();command(8,3);command(14,3);command(15,3);
  command(9,0);check(response[4]==0 && response[17]==0,"retired selectors leave engine stopped");
  // Production control rejects an invalid LAB mode before the wave engine.
  clear_args();args[0]=1;args[1]=6;args[3]=3;args[4]=16;command(2,49);
  clear_args();args[0]=6;args[1]=256;args[3]=1;command(32,0);
  for(n=0;n<256;n++)begin
   step=(60'h10000000000000*(n+1))+60'h1000000;
   clear_args();args[0]=n;args[1]=n%2;args[2]=step[31:0];args[3]={4'b0,step[59:32]};args[6]=65535;command(33,0);
  end
  for(n=0;n<6;n++)begin clear_args();args[0]=n;args[1]=seq[n];command(34,0);end
  clear_args();command(35,0);check(response[17]==1,"preloaded five points");
  clear_args();command(36,0);repeat(200)@(negedge wclk);
  clear_args();command(9,0);check(response[4]==1 && response[5]==0 && response[42]==32'hffffffff && response[50]==1 && markers==0,"START arms without output");
  check(data==0,"all RF and trigger DACs silent before first trigger");
  @(negedge wclk);trigger_in=1;repeat(8)@(negedge wclk);trigger_in=0;repeat(200)@(negedge wclk);
  clear_args();command(9,0);check(response[42]==255,"first trigger outputs first code");
  check(response[16]!=0 && markers==1,"initial output confirmed at final boundary");
  for(idx=1;idx<=13;idx++)begin
   @(negedge wclk);trigger_in=1;repeat(8)@(negedge wclk);trigger_in=0;
   repeat(200)@(negedge wclk);
   clear_args();command(9,0);
   check(response[27]==idx+1 && response[41]==idx%6 && response[42]==seq[idx%6],"trigger advances exact code");
   check(response[4]==1 && response[5]==0 && response[16]==response[44],"output running fault free and event identity");
   check(markers==idx+1,"one final-boundary marker per switch");
   if(seq[idx%6]%2==0)check(data[3*256+:256]==0 && data[5*256+:256]==0 && data[7*256+:256]==0,"unused second RF path zero");
   else check(data[2*256+:256]==0 && data[4*256+:256]==0 && data[6*256+:256]==0,"unused first RF path zero");
  end
  // Sink stall must invalidate the event and terminate output.
  ready=0;repeat(100)@(negedge wclk);ready=255;
  clear_args();command(9,0);check(response[5]==1 && response[4]==0 && response[16]==0,"stall faults and invalidates timing");
  clear_args();command(1,0);check(response[4]==0,"stop");
  fault_generation=response[35];
  clear_args();command(32,40);command(9,0);
  check(response[0]==3 && response[35]==fault_generation && response[5]==1 && response[17]==0,
   "rejected CW BEGIN preserves generation and existing fault");
  check(data==0,"rejected CW BEGIN retains silent faulted output");
  // Cold dispatch is registered: reload must clear both child/engine faults.
  clear_args();args[0]=6;args[1]=256;args[3]=1;command(32,0);
  for(n=0;n<256;n++)begin
   step=(60'h10000000000000*(n+1))+60'h1000000;
   clear_args();args[0]=n;args[1]=n%2;args[2]=step[31:0];args[3]={4'b0,step[59:32]};args[6]=65535;command(33,0);
  end
  for(n=0;n<6;n++)begin clear_args();args[0]=n;args[1]=seq[n];command(34,0);end
  clear_args();command(35,0);clear_args();command(36,0);repeat(200)@(negedge wclk);
  check(data==0,"fault reload also waits for first trigger");
  @(negedge wclk);trigger_in=1;repeat(8)@(negedge wclk);trigger_in=0;repeat(200)@(negedge wclk);
  clear_args();command(9,0);
  check(response[4]==1 && response[5]==0 && response[16]!=0 && markers==15,"fault reload outputs at final boundary");
  clear_args();command(1,0);
  // Random mode through the real mailbox, DDS, RF and marker pipelines.
  clear_args();args[0]=0;args[1]=3;args[2]=1;args[3]=123;command(32,0);
  for(n=0;n<3;n++)begin
   step=(60'h10000000000000*(n+1))+60'h1000000;
   clear_args();args[0]=n;args[1]=n%2;args[2]=step[31:0];args[3]={4'b0,step[59:32]};args[6]=65535;command(33,0);
  end
  clear_args();command(35,0);clear_args();command(36,0);repeat(200)@(negedge wclk);
  check(data==0,"random START silent");
  last_random=-1;
  for(idx=0;idx<20;idx++)begin
   @(negedge wclk);trigger_in=1;repeat(8)@(negedge wclk);trigger_in=0;repeat(200)@(negedge wclk);
   clear_args();command(9,0);
   check(response[42]<3 && response[42]!=last_random && response[46]==1,"random hop no adjacent repeat");last_random=response[42];
   check(response[27]==idx+1 && response[16]==response[44],"random accepted trigger and DAC event identity");
   check(response[5]==0 && response[49]==123 && response[50]==0,"random status and seed");
  end
  clear_args();command(1,0);
  $display("CW_INTEGRATED_PASS points=256 codes=6 switches=13 loops=2 fault_reload=1 invalid_mode=1 final_markers=%0d checks=%0d",markers,checks);$finish;
 end
endmodule
