`timescale 1ns/1ps
module tb_rf_envelope;
 localparam int CASE_COUNT=6;
 reg aclk=0,wclk=0,aresetn=0,wresetn=0;
 always #5 aclk=~aclk;
 always #1.25 wclk=~wclk;
 reg [15:0] awaddr=0,araddr=0;reg [31:0] wdata=0;
 reg [3:0] wstrb=15;reg awvalid=0,wvalid=0,bready=0,arvalid=0,rready=0;
 wire awready,wready,bvalid,arready,rvalid;wire [1:0] bresp,rresp;wire [31:0] rdata;
 reg [7:0] ready=255;
 wire [7:0] valid,qready;wire [2047:0] data;wire [191:0] debug_trace;
 waveform_axi_registers dut(.s_axi_aclk(aclk),.s_axi_aresetn(aresetn),.wave_clk(wclk),.wave_aresetn(wresetn),
 .s_axi_awaddr(awaddr),.s_axi_awprot(3'b0),.s_axi_awvalid(awvalid),.s_axi_awready(awready),
 .s_axi_wdata(wdata),.s_axi_wstrb(wstrb),.s_axi_wvalid(wvalid),.s_axi_wready(wready),
 .s_axi_bresp(bresp),.s_axi_bvalid(bvalid),.s_axi_bready(bready),
 .s_axi_araddr(araddr),.s_axi_arprot(3'b0),.s_axi_arvalid(arvalid),.s_axi_arready(arready),
 .s_axi_rdata(rdata),.s_axi_rresp(rresp),.s_axi_rvalid(rvalid),.s_axi_rready(rready),
 .q00_axis_tdata(256'b0),.q00_axis_tvalid(1'b0),.q00_axis_tready(qready[0]),
 .m00_axis_tdata(data[0*256+:256]),.m00_axis_tvalid(valid[0]),.m00_axis_tready(ready[0]),
 .q02_axis_tdata(256'b0),.q02_axis_tvalid(1'b0),.q02_axis_tready(qready[1]),
 .m02_axis_tdata(data[1*256+:256]),.m02_axis_tvalid(valid[1]),.m02_axis_tready(ready[1]),
 .q10_axis_tdata(256'b0),.q10_axis_tvalid(1'b0),.q10_axis_tready(qready[2]),
 .m10_axis_tdata(data[2*256+:256]),.m10_axis_tvalid(valid[2]),.m10_axis_tready(ready[2]),
 .q12_axis_tdata(256'b0),.q12_axis_tvalid(1'b0),.q12_axis_tready(qready[3]),
 .m12_axis_tdata(data[3*256+:256]),.m12_axis_tvalid(valid[3]),.m12_axis_tready(ready[3]),
 .q20_axis_tdata(256'b0),.q20_axis_tvalid(1'b0),.q20_axis_tready(qready[4]),
 .m20_axis_tdata(data[4*256+:256]),.m20_axis_tvalid(valid[4]),.m20_axis_tready(ready[4]),
 .q22_axis_tdata(256'b0),.q22_axis_tvalid(1'b0),.q22_axis_tready(qready[5]),
 .m22_axis_tdata(data[5*256+:256]),.m22_axis_tvalid(valid[5]),.m22_axis_tready(ready[5]),
 .q30_axis_tdata(256'b0),.q30_axis_tvalid(1'b0),.q30_axis_tready(qready[6]),
 .m30_axis_tdata(data[6*256+:256]),.m30_axis_tvalid(valid[6]),.m30_axis_tready(ready[6]),
 .q32_axis_tdata(256'b0),.q32_axis_tvalid(1'b0),.q32_axis_tready(qready[7]),
 .m32_axis_tdata(data[7*256+:256]),.m32_axis_tvalid(valid[7]),.m32_axis_tready(ready[7]),
 .trigger_in(1'b0),.quality_running(1'b0),.quality_safe_idle(1'b1),.correction_fault(1'b0),.debug_trace(debug_trace));
 wire gpio_marker;
 rf_envelope_gpio gpio(.clk(wclk),.resetn(wresetn),.debug_trace(debug_trace),
 .legacy0_o(1'b0),.legacy0_t(1'b0),.legacy1_o(1'b0),.legacy1_t(1'b0),
 .pad0_i(1'b0),.pad1_i(1'b0),.legacy0_i(),.legacy1_i(),.pad0_o(),.pad0_t(),.pad1_o(gpio_marker),.pad1_t());
 reg [31:0] args[0:31],response[0:63],counts[0:7],geometry[0:5];
 reg [831:0] profiles[0:1];reg [511:0] slots[0:0];reg [703:0] segments[0:255];
 integer checks=0,commands=0,cycle=0,frames=0,total_samples=0,first_wave=-1,frame_origin=0;
 integer period_words=0,current_case=0;
 reg monitor=0;
 reg [31:0] want_gate;
 integer ordinal,frame_sample;
 reg [63:0] first_timestamp;
 task automatic check(input bit good,input string why);
  begin checks++;if(!good)$fatal(1,"PRI_MARKER_FAIL case=%0d cycle=%0d %s",current_case,cycle,why);end
 endtask
 always @(posedge wclk)begin
  cycle++;
  if(monitor && wresetn && valid==255 && ready==255)begin
   if(first_wave<0 && dut.u_engine.sink_meta[1:0]!=0)begin
    first_wave=cycle;frame_origin=cycle-geometry[counts[6]*3]/16;
   end
   for(integer tile=2;tile<4;tile++)
    check(data[tile*512+:512]===data[512+:512],"six signal DACs remain mirrored");
   want_gate=0;
   for(integer ch=0;ch<2;ch++)begin
    for(integer lane=0;lane<16;lane++)begin
     frame_sample=first_wave<0?0:((cycle-frame_origin)*16+lane)%(period_words*16);
     want_gate[ch*16+lane]=first_wave>=0 && geometry[ch*3+2] &&
      frame_sample>=geometry[ch*3] && frame_sample<geometry[ch*3]+geometry[ch*3+1];
     check(data[ch*256+lane*16+:16]===(want_gate[ch*16+lane]?16'h4000:16'h0000),
       $sformatf("DAC%0d gate follows configured RF sample %0d, including fine boundaries",ch,frame_sample));
     if(!want_gate[ch*16+lane])
      check(data[(ch+2)*256+lane*16+:16]===0,"RF output is zero outside the same gate");
     total_samples++;
    end
   end
   if(first_wave>=0 && (cycle-first_wave)%period_words==0)frames++;
   check(debug_trace[190]===(|want_gate),"GPIO input follows union of both accepted channel envelopes");
   #0.001;check(gpio_marker===(|want_gate),"GPIO envelope has no pulse extension or extra word");
  end
 end
 task automatic write_axi(input [15:0] address,input [31:0] value);
  integer guard;begin
   @(negedge aclk);awaddr=address;wdata=value;awvalid=1;wvalid=1;bready=0;
   guard=0;do begin @(posedge aclk);if(guard++>1000)$fatal(1,"AXI AW");end while(!awready || !wready);
   @(negedge aclk);awvalid=0;wvalid=0;bready=1;
   guard=0;do begin @(posedge aclk);if(guard++>1000)$fatal(1,"AXI B");end while(!bvalid);
   check(bresp===0,"AXI BRESP");@(negedge aclk);bready=0;
  end
 endtask
 task automatic read_axi(input [15:0] address,output [31:0] value);
  integer guard;begin
   @(negedge aclk);araddr=address;arvalid=1;rready=0;
   guard=0;do begin @(posedge aclk);if(guard++>1000)$fatal(1,"AXI AR");end while(!arready);
   @(negedge aclk);arvalid=0;rready=1;
   guard=0;do begin @(posedge aclk);if(guard++>1000)$fatal(1,"AXI R");end while(!rvalid);
   check(rresp===0,"AXI RRESP");value=rdata;@(negedge aclk);rready=0;
  end
 endtask
 task automatic clear_args;begin for(integer i=0;i<32;i++)args[i]=0;end endtask
 task automatic command(input integer opcode);
  integer guard;reg [31:0] status,rc;begin
   guard=0;read_axi(8,status);
   while(!status[2] || status[0])begin read_axi(8,status);if(guard++>10000)$fatal(1,"not ready");end
   for(integer i=0;i<32;i++)write_axi(16'h100+i*4,args[i]);
   write_axi(16'h010,opcode);commands++;guard=0;read_axi(8,status);
   while(status[0])begin read_axi(8,status);if(guard++>300000)$fatal(1,"command timeout op=%0d",opcode);end
   read_axi(12,rc);check(rc===0,$sformatf("command=%0d rc=%0d",opcode,rc));
   for(integer i=0;i<38;i++)read_axi(16'h200+i*4,response[i]);
  end
 endtask
 task automatic load_case(input integer number);
  integer offset;reg [511:0] slot;begin
   monitor=0;current_case=number;clear_args();command(1);
   $readmemh($sformatf("case%0d_counts.mem",number),counts);
   $readmemh($sformatf("case%0d_geometry.mem",number),geometry);
   $readmemh($sformatf("case%0d_profiles.mem",number),profiles);
   $readmemh($sformatf("case%0d_slots.mem",number),slots);
   $readmemh($sformatf("case%0d_segments.mem",number),segments,0,counts[4]-1);
   clear_args();args[0]=number+1;args[1]=counts[2];args[3]=3;args[4]=counts[3];command(2);
   offset=0;
   for(integer p=0;p<2;p++)begin
    clear_args();for(integer w=0;w<26;w++)args[w]=profiles[p][w*32+:32];args[26]=p;command(3);
    for(integer seg=0;seg<profiles[p][22*32+:32];seg++)begin
     clear_args();for(integer w=0;w<22;w++)args[w]=segments[offset][w*32+:32];command(4);offset++;
    end
    clear_args();args[0]=p;command(5);command(11);
   end
   slot=slots[0];clear_args();args[0]=0;args[1]=slot[1*32+:32];args[2]=slot[3*32+:32];args[3]=slot[6*32+:32];
   args[4]=slot[4*32+:32];args[5]=slot[7*32+:32];args[6]={30'b0,slot[5*32],slot[2*32]};
   args[7]={slot[14*32+:8],slot[13*32+:8],slot[12*32+:8],slot[11*32+:8]};command(12);
   clear_args();args[0]=number+1;args[1]=counts[2];command(6);
   frames=0;first_wave=-1;period_words=counts[5];monitor=1;
   clear_args();args[0]=number+1;args[1]=2;args[2]=number+1;command(7);
   first_timestamp={response[14],response[13]};
   repeat(4*period_words)@(negedge wclk);
   clear_args();command(9);
   check({response[14],response[13]}===first_timestamp,"periodic markers preserve first-new timestamp");
   check(response[16]==number+1 && response[5]==0,"owner retained and no fault");
   check(frames>=4,"at least four consecutive complete PRI windows checked");
   monitor=0;clear_args();command(1);
   repeat(period_words+40)begin @(negedge wclk);check(data[511:0]===0 && gpio_marker===0,"no markers after STOP completes");end
   $display("RF_ENVELOPE_CASE_PASS case=%0d period_words=%0d frames=%0d",number,period_words,frames);
  end
 endtask
 initial begin
  repeat(20)@(negedge aclk);aresetn=1;wresetn=1;repeat(80)@(negedge aclk);
  for(integer c=0;c<CASE_COUNT;c++)load_case(c);
  $display("RF_ENVELOPE_PASS cases=%0d samples=%0d checks=%0d",CASE_COUNT,total_samples,checks);$finish;
 end
 initial begin #5000000;$fatal(1,"PRI_MARKER_TIMEOUT");end
endmodule
