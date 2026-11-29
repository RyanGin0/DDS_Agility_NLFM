`timescale 1ns/1ps
`default_nettype none
// AXI-Lite registers exchange commands and response snapshots with the waveform clock domain.
module waveform_axi_registers (
 input wire s_axi_aclk,
 input wire s_axi_aresetn,
 input wire wave_clk,
 input wire wave_aresetn,
 input wire [15:0] s_axi_awaddr,
 input wire [2:0] s_axi_awprot,
 input wire s_axi_awvalid,
 output wire s_axi_awready,
 input wire [31:0] s_axi_wdata,
 input wire [3:0] s_axi_wstrb,
 input wire s_axi_wvalid,
 output wire s_axi_wready,
 output wire [1:0] s_axi_bresp,
 output wire s_axi_bvalid,
 input wire s_axi_bready,
 input wire [15:0] s_axi_araddr,
 input wire [2:0] s_axi_arprot,
 input wire s_axi_arvalid,
 output wire s_axi_arready,
 output wire [31:0] s_axi_rdata,
 output wire [1:0] s_axi_rresp,
 output wire s_axi_rvalid,
 input wire s_axi_rready,
 input wire [255:0] q00_axis_tdata,
 input wire q00_axis_tvalid,
 output wire q00_axis_tready,
 output wire [255:0] m00_axis_tdata,
 output wire m00_axis_tvalid,
 input wire m00_axis_tready,
 input wire [255:0] q02_axis_tdata,
 input wire q02_axis_tvalid,
 output wire q02_axis_tready,
 output wire [255:0] m02_axis_tdata,
 output wire m02_axis_tvalid,
 input wire m02_axis_tready,
 input wire [255:0] q10_axis_tdata,
 input wire q10_axis_tvalid,
 output wire q10_axis_tready,
 output wire [255:0] m10_axis_tdata,
 output wire m10_axis_tvalid,
 input wire m10_axis_tready,
 input wire [255:0] q12_axis_tdata,
 input wire q12_axis_tvalid,
 output wire q12_axis_tready,
 output wire [255:0] m12_axis_tdata,
 output wire m12_axis_tvalid,
 input wire m12_axis_tready,
 input wire [255:0] q20_axis_tdata,
 input wire q20_axis_tvalid,
 output wire q20_axis_tready,
 output wire [255:0] m20_axis_tdata,
 output wire m20_axis_tvalid,
 input wire m20_axis_tready,
 input wire [255:0] q22_axis_tdata,
 input wire q22_axis_tvalid,
 output wire q22_axis_tready,
 output wire [255:0] m22_axis_tdata,
 output wire m22_axis_tvalid,
 input wire m22_axis_tready,
 input wire [255:0] q30_axis_tdata,
 input wire q30_axis_tvalid,
 output wire q30_axis_tready,
 output wire [255:0] m30_axis_tdata,
 output wire m30_axis_tvalid,
 input wire m30_axis_tready,
 input wire [255:0] q32_axis_tdata,
 input wire q32_axis_tvalid,
 output wire q32_axis_tready,
 output wire [255:0] m32_axis_tdata,
 output wire m32_axis_tvalid,
 input wire m32_axis_tready,
 input wire quality_running,quality_safe_idle,correction_fault,trigger_in,
 output wire [191:0] debug_trace
);

 wire axi_resetn,wave_resetn,axi_protocol_ready,wave_protocol_ready;
 clock_domain_session u_session(.s_axi_aclk(s_axi_aclk),.s_axi_aresetn(s_axi_aresetn),
  .wave_clk(wave_clk),.wave_aresetn(wave_aresetn),.axi_resetn(axi_resetn),.wave_resetn(wave_resetn),
  .axi_protocol_ready(axi_protocol_ready),.wave_protocol_ready(wave_protocol_ready));
 wire cmd_busy;wire [31:0] command_result;wire [2047:0] response;
 reg launch;reg [31:0] opcode;reg [1023:0] arguments;
 reg aw_seen,w_seen,bvalid,rvalid;reg [15:0] aw_address;reg [31:0] wd,rdata;
 reg [3:0] ws;reg [1:0] bresp,rresp;
 assign s_axi_awready=axi_resetn && !aw_seen && !bvalid;
 assign s_axi_wready=axi_resetn && !w_seen && !bvalid;
 assign s_axi_bvalid=bvalid;assign s_axi_bresp=bresp;
 assign s_axi_arready=axi_resetn && !rvalid;
 assign s_axi_rvalid=rvalid;assign s_axi_rdata=rdata;assign s_axi_rresp=rresp;
 reg [4:0] ctrl_guard,wave_guard;
 wire control_ready=axi_protocol_ready && ctrl_guard==31;
 wire wave_send,cmd_rcv,cmd_req;wire [1023:0] cmd_payload,cmd_at_wave;
 wire response_req,response_rcv;wire [2047:0] response_at_axi;
 wire response_chunk_request;
 reg response_chunk_ack;
 wire [1023:0] response_chunk_at_axi;
 reg [1023:0] response_chunk;
 reg [2047:0] response_assembled;
 reg response_assembled_valid,response_chunk_index;
 reg [2:0] response_state=0;
 assign response_req=response_assembled_valid;
 assign response_at_axi=response_assembled;
 always @(posedge s_axi_aclk)begin
  if(!axi_protocol_ready)ctrl_guard<=0;
  else if(ctrl_guard!=31)begin
   if((response_chunk_request || response_req) || cmd_rcv)ctrl_guard<=0;else ctrl_guard<=ctrl_guard+1;
  end
 end
 always @(posedge wave_clk)begin
  if(!wave_protocol_ready)wave_guard<=0;
  else if(wave_guard!=31)begin
   if(cmd_req || response_rcv)wave_guard<=0;else wave_guard<=wave_guard+1;
  end
 end
 wire wave_ready=wave_protocol_ready && wave_guard==31;
 always @(posedge s_axi_aclk)begin
  if(!axi_resetn)begin
   aw_seen<=0;w_seen<=0;bvalid<=0;rvalid<=0;bresp<=0;rresp<=0;aw_address<=0;wd<=0;ws<=0;
   rdata<=0;launch<=0;opcode<=0;arguments<=0;
  end else begin
   launch<=0;
   if(s_axi_awready && s_axi_awvalid)begin aw_seen<=1;aw_address<=s_axi_awaddr;end
   if(s_axi_wready && s_axi_wvalid)begin w_seen<=1;wd<=s_axi_wdata;ws<=s_axi_wstrb;end
   if(bvalid && s_axi_bready)bvalid<=0;
   if(aw_seen && w_seen && !bvalid)begin
    aw_seen<=0;w_seen<=0;bvalid<=1;bresp<=0;
    if(ws!=4'hf || aw_address[1:0]!=0 || !control_ready || cmd_busy || launch)bresp<=2;
    else if(aw_address>=16'h100 && aw_address<16'h180)arguments[((aw_address-16'h100)>>2)*32+:32]<=wd;
    else if(aw_address==16'h010)begin opcode<=wd;launch<=1;end
    else bresp<=2;
   end
   if(rvalid && s_axi_rready)rvalid<=0;
   if(s_axi_arready && s_axi_arvalid)begin
    rvalid<=1;rresp<=0;rdata<=0;
    if(s_axi_araddr[1:0]!=0)rresp<=2;
    else case(s_axi_araddr)
     16'h000:rdata<=32'h56313038;
     16'h004:rdata<=32'h00030004;
     16'h014:rdata<=32'h43575132;
     16'h008:rdata<={29'b0,control_ready,1'b0,cmd_busy || launch};
     16'h00c:rdata<=command_result;
     default:if(s_axi_araddr>=16'h200 && s_axi_araddr<16'h300)rdata<=response[((s_axi_araddr-16'h200)>>2)*32+:32];
      else if(s_axi_araddr>=16'h100 && s_axi_araddr<16'h180)rdata<=arguments[((s_axi_araddr-16'h100)>>2)*32+:32];
      else rresp<=2;
    endcase
   end
  end
 end
 reg cmd_ack,cmd_valid;reg response_send=1'b0,response_pending=1'b0;reg [1023:0] wave_command;
 wire wave_done;wire [2047:0] wave_reply;reg [2047:0] reply_hold;
 reg [2047:0] reply_pending;
 wire response_ack;
 xpm_cdc_handshake #(.WIDTH(1024),.DEST_EXT_HSK(1),.DEST_SYNC_FF(4),.SRC_SYNC_FF(4),.INIT_SYNC_FF(1),.SIM_ASSERT_CHK(1)) u_command (
  .src_clk(s_axi_aclk),.src_in(cmd_payload),.src_send(wave_send),.src_rcv(cmd_rcv),
  .dest_clk(wave_clk),.dest_out(cmd_at_wave),.dest_req(cmd_req),.dest_ack(cmd_ack));
 // One width-bounded XPM mailbox serializes two halves of one frozen
 // snapshot. Upper fields become visible only after both chunks arrive.
 xpm_cdc_handshake #(.WIDTH(1024),.DEST_EXT_HSK(1),.DEST_SYNC_FF(4),.SRC_SYNC_FF(4),.INIT_SYNC_FF(1),.SIM_ASSERT_CHK(1)) u_response (
  .src_clk(wave_clk),.src_in(response_chunk),.src_send(response_send),.src_rcv(response_rcv),
  .dest_clk(s_axi_aclk),.dest_out(response_chunk_at_axi),.dest_req(response_chunk_request),.dest_ack(response_chunk_ack));
 always @(posedge s_axi_aclk)begin
  if(!control_ready)begin
   response_chunk_ack<=response_chunk_request;response_chunk_index<=0;
   response_assembled_valid<=0;response_assembled<=0;
  end else begin
   if(!response_chunk_request)response_chunk_ack<=0;
   if(response_assembled_valid && response_ack)response_assembled_valid<=0;
   if(response_chunk_request && !response_chunk_ack)begin
    response_chunk_ack<=1;
    if(!response_chunk_index)begin
     response_assembled[1023:0]<=response_chunk_at_axi;response_chunk_index<=1;
    end else begin
     response_assembled[2047:1024]<=response_chunk_at_axi;
     response_chunk_index<=0;response_assembled_valid<=1;
    end
   end
  end
 end
 // Payload may change while invalid. Only cmd_valid authorizes consumption.
 // Capture on the same edge as before, without a 1024-bit mailbox-enable tree.
 always @(posedge wave_clk)wave_command<=cmd_at_wave;
 always @(posedge wave_clk)begin
  if(!wave_ready)begin
   cmd_valid<=0;cmd_ack<=cmd_req;response_send<=response_send && !response_rcv;response_pending<=0;response_state<=0;
  end else begin
   cmd_valid<=0;
   if(!cmd_req)cmd_ack<=0;
   if(cmd_req && !cmd_ack)begin cmd_ack<=1;cmd_valid<=1;end
   case(response_state)
    0:if(response_pending && !response_rcv)begin
     reply_hold<=reply_pending;response_chunk<=reply_pending[1023:0];
     response_send<=1;response_pending<=0;response_state<=1;
    end
    1:if(response_rcv)begin response_send<=0;response_state<=2;end
    2:if(!response_rcv)begin response_chunk<=reply_hold[2047:1024];response_send<=1;response_state<=3;end
    3:if(response_rcv)begin response_send<=0;response_state<=4;end
    4:if(!response_rcv)response_state<=0;
    default:response_state<=0;
   endcase
   if(wave_done)begin reply_pending<=wave_reply;response_pending<=1;end
  end
 end
 wire base_fault_ctrl,base_fault_wave;
 xpm_cdc_single #(.DEST_SYNC_FF(4),.INIT_SYNC_FF(1),.SRC_INPUT_REG(1)) u_fault (
  .src_clk(s_axi_aclk),.src_in(base_fault_ctrl),.dest_clk(wave_clk),.dest_out(base_fault_wave));
 waveform_command_decoder u_control(.clk(s_axi_aclk),.resetn(axi_resetn),.session_ready(control_ready),
  .launch(launch),.opcode(opcode),.arguments(arguments),.busy(cmd_busy),.result(command_result),.response(response),
  .wave_send(wave_send),.wave_command(cmd_payload),.wave_received(cmd_rcv),
  .wave_reply_valid(response_req),.wave_reply(response_at_axi),.wave_reply_ack(response_ack),.base_fault(base_fault_ctrl));
 wire [2047:0] quality_data,sink_data;wire [7:0] quality_valid,quality_ready,sink_valid,sink_ready;
 // Register the session guard once before local engine controls. No
 // combinational wave_guard decode is connected to sample payload resets.
 reg engine_resetn;
 always @(posedge wave_clk or negedge wave_resetn)begin
  if(!wave_resetn)engine_resetn<=0;else engine_resetn<=wave_ready;
 end
 // Tile0 Block0 marks CH0 (low band); Block2 marks CH1 (high band).
 // Tile1..3 carry the corresponding RF sample streams.
 waveform_engine #(.TILE0_TRIGGER(1)) u_engine(.clk(wave_clk),.resetn(engine_resetn),.physical_resetn(wave_resetn),.cmd_valid(cmd_valid),.command(wave_command),
  .cmd_done(wave_done),.reply(wave_reply),.base_fault(base_fault_wave),.correction_fault(correction_fault),.trigger_in(trigger_in),
  .quality_data(quality_data),.quality_valid(quality_valid),.quality_ready(quality_ready),
  .quality_running(quality_running),.quality_safe_idle(quality_safe_idle),
  .sink_data(sink_data),.sink_valid(sink_valid),.sink_ready(sink_ready),.debug_trace(debug_trace));
 assign quality_data[0+:256]=q00_axis_tdata;assign quality_valid[0]=q00_axis_tvalid;assign q00_axis_tready=quality_ready[0];
 assign m00_axis_tdata=sink_data[0+:256];assign m00_axis_tvalid=sink_valid[0];assign sink_ready[0]=m00_axis_tready;
 assign quality_data[256+:256]=q02_axis_tdata;assign quality_valid[1]=q02_axis_tvalid;assign q02_axis_tready=quality_ready[1];
 assign m02_axis_tdata=sink_data[256+:256];assign m02_axis_tvalid=sink_valid[1];assign sink_ready[1]=m02_axis_tready;
 assign quality_data[512+:256]=q10_axis_tdata;assign quality_valid[2]=q10_axis_tvalid;assign q10_axis_tready=quality_ready[2];
 assign m10_axis_tdata=sink_data[512+:256];assign m10_axis_tvalid=sink_valid[2];assign sink_ready[2]=m10_axis_tready;
 assign quality_data[768+:256]=q12_axis_tdata;assign quality_valid[3]=q12_axis_tvalid;assign q12_axis_tready=quality_ready[3];
 assign m12_axis_tdata=sink_data[768+:256];assign m12_axis_tvalid=sink_valid[3];assign sink_ready[3]=m12_axis_tready;
 assign quality_data[1024+:256]=q20_axis_tdata;assign quality_valid[4]=q20_axis_tvalid;assign q20_axis_tready=quality_ready[4];
 assign m20_axis_tdata=sink_data[1024+:256];assign m20_axis_tvalid=sink_valid[4];assign sink_ready[4]=m20_axis_tready;
 assign quality_data[1280+:256]=q22_axis_tdata;assign quality_valid[5]=q22_axis_tvalid;assign q22_axis_tready=quality_ready[5];
 assign m22_axis_tdata=sink_data[1280+:256];assign m22_axis_tvalid=sink_valid[5];assign sink_ready[5]=m22_axis_tready;
 assign quality_data[1536+:256]=q30_axis_tdata;assign quality_valid[6]=q30_axis_tvalid;assign q30_axis_tready=quality_ready[6];
 assign m30_axis_tdata=sink_data[1536+:256];assign m30_axis_tvalid=sink_valid[6];assign sink_ready[6]=m30_axis_tready;
 assign quality_data[1792+:256]=q32_axis_tdata;assign quality_valid[7]=q32_axis_tvalid;assign q32_axis_tready=quality_ready[7];
 assign m32_axis_tdata=sink_data[1792+:256];assign m32_axis_tvalid=sink_valid[7];assign sink_ready[7]=m32_axis_tready;
endmodule
`default_nettype wire
