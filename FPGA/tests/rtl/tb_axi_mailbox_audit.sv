`timescale 1ns/1ps
module tb_axi_mailbox_audit;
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
 waveform_axi_adapter dut(.s_axi_aclk(aclk),.s_axi_aresetn(aresetn),.wave_clk(wclk),.wave_aresetn(wresetn),
 .s_axi_awaddr(awaddr),.s_axi_awprot(3'b0),.s_axi_awvalid(awvalid),.s_axi_awready(awready),
 .s_axi_wdata(wdata),.s_axi_wstrb(wstrb),.s_axi_wvalid(wvalid),.s_axi_wready(wready),
 .s_axi_bresp(bresp),.s_axi_bvalid(bvalid),.s_axi_bready(bready),
 .s_axi_araddr(araddr),.s_axi_arprot(3'b0),.s_axi_arvalid(arvalid),.s_axi_arready(arready),
 .s_axi_rdata(rdata),.s_axi_rresp(rresp),.s_axi_rvalid(rvalid),.s_axi_rready(rready),
 .m00_axis_tdata(data[0*256+:256]),.m00_axis_tvalid(valid[0]),.m00_axis_tready(ready[0]),
 .m02_axis_tdata(data[1*256+:256]),.m02_axis_tvalid(valid[1]),.m02_axis_tready(ready[1]),
 .m10_axis_tdata(data[2*256+:256]),.m10_axis_tvalid(valid[2]),.m10_axis_tready(ready[2]),
 .m12_axis_tdata(data[3*256+:256]),.m12_axis_tvalid(valid[3]),.m12_axis_tready(ready[3]),
 .m20_axis_tdata(data[4*256+:256]),.m20_axis_tvalid(valid[4]),.m20_axis_tready(ready[4]),
 .m22_axis_tdata(data[5*256+:256]),.m22_axis_tvalid(valid[5]),.m22_axis_tready(ready[5]),
 .m30_axis_tdata(data[6*256+:256]),.m30_axis_tvalid(valid[6]),.m30_axis_tready(ready[6]),
 .m32_axis_tdata(data[7*256+:256]),.m32_axis_tvalid(valid[7]),.m32_axis_tready(ready[7]),
 .trigger_in(trigger_in),.debug_trace(debug_trace));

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
    if(guard++>300000)$fatal(1,"V108_LAB_FAIL command timeout op=%0d engine=%0d control=%0d",opcode,dut.u_core.u_engine.state,dut.u_core.u_control.state);
   end
   read_axi(12,rc);check(rc===expected,$sformatf("command=%0d rc=%0d expected=%0d",opcode,rc,expected));
   if(opcode!=33 && opcode!=34)for(integer i=0;i<64;i++)read_axi(16'h200+i*4,response[i]);
  end
 endtask



 task split_write(input bit data_first,input [15:0] address,input [3:0] strobe,input [1:0] expected);
  begin
   @(negedge aclk);awaddr=address;wdata=32'hdeadbeef;wstrb=strobe;awvalid=!data_first;wvalid=data_first;bready=0;
   @(posedge aclk);check(data_first?wready:awready,"first channel ready");
   @(negedge aclk);awvalid=0;wvalid=0;
   repeat(3)@(negedge aclk);check(!bvalid,"no write before both channels");
   awvalid=data_first;wvalid=!data_first;
   @(posedge aclk);check(data_first?awready:wready,"second channel ready");
   @(negedge aclk);awvalid=0;wvalid=0;
   wait(bvalid);repeat(4)begin @(negedge aclk);check(bvalid && bresp===expected,"B response held under stall");end
   bready=1;@(negedge aclk);bready=0;
  end
 endtask
 reg [31:0] value;
 initial begin
  repeat(10)@(negedge aclk);aresetn=1;wresetn=1;repeat(200)@(negedge aclk);
  read_axi(0,value);check(value==32'h56313038,"ABI ID");read_axi(4,value);check(value==32'h00030003,"ABI version");
  split_write(0,16'h100,15,0);split_write(1,16'h17c,15,0);read_axi(16'h17c,value);check(value==32'hdeadbeef,"independent AW W");
  split_write(1,16'h100,7,2);split_write(0,16'h101,15,2);split_write(1,16'h180,15,2);
  @(negedge aclk);araddr=16'h001;arvalid=1;@(posedge aclk);check(arready,"AR ready");@(negedge aclk);arvalid=0;
  wait(rvalid);repeat(4)begin @(negedge aclk);check(rvalid && rresp===2 && rdata===0,"R error stable");end
  rready=1;@(negedge aclk);rready=0;
  clear_args();command(9,0);check(response[40]==32'h43575132 && response[53]==256 && response[54]==256,"two chunk snapshot");
  clear_args();command(8,3);command(14,3);command(15,3);
  clear_args();command(3,41);command(32,40);
  // Remote reset drops protocol readiness, but must not cancel a local AXI read response.
  @(negedge aclk);araddr=0;arvalid=1;@(posedge aclk);@(negedge aclk);arvalid=0;wait(rvalid);
  wresetn=0;repeat(5)@(negedge aclk);check(rvalid && rdata==32'h56313038,"remote reset preserves local AXI response");
  rready=1;@(negedge aclk);rready=0;wresetn=1;repeat(200)@(negedge aclk);
  clear_args();command(9,0);check(response[3]==0 && response[4]==0,"remote reset empties session");
  $display("PASS tb_axi_mailbox_audit independent AW W, stalled responses, ABI, decoder rejects, reset, two chunk CDC");$finish;
 end
 initial begin #2000000;$fatal(1,"timeout");end
endmodule
