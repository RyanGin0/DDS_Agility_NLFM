`timescale 1ns/1ps
`default_nettype none
// Two logical channels mirrored at eight registered DAC boundaries. A stalled sample stream
// is invalid: do not queue/replay it. Stop, reload and start a new experiment.
module dac_stream_fanout #(
 parameter integer LOCAL_SOURCE_ZERO=0,
 parameter integer ALWAYS_VALID_SOURCE=0,
 parameter integer LOCAL_TILE_DATA=0,
 parameter integer LOCAL_CLEAR_TREE=0,
 parameter integer TILE0_TRIGGER=0
) (
 input wire clk,resetn,sync_clear,
 input wire [511:0] source_data,
 input wire [2047:0] source_tile_data,
 input wire [1:0] source_valid,
 input wire [129:0] source_meta,
 input wire [31:0] source_zero,
 input wire [31:0] source_gate,
 input wire [7:0] sink_ready,
 output reg [2047:0] sink_data=2048'd0,
 output reg [7:0] sink_valid,
 output reg [129:0] sink_meta,
 output wire step_ce,busy,word_complete,tail_complete,
 output reg fault
);
 // The session clear is registered locally before driving payload flops.
 // Only the clean physical reset drives asynchronous reset pins.
 (* KEEP="TRUE", MAX_FANOUT=64 *) reg [31:0] clear_local;
 reg clear_meta;
 (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg [3:0] clear_seed;
 wire stalled=(|sink_meta[1:0]) && (ALWAYS_VALID_SOURCE?!(&sink_ready):(|(sink_valid & ~sink_ready)));
 // source_zero is registered beside source_data by the producer. It moves
 // source payload clearing to this existing boundary, without another beat.
 // The disabled parameter also masks an unconnected legacy input completely.
 wire [31:0] applied_source_zero=LOCAL_SOURCE_ZERO ? source_zero : 32'd0;
 // Each gate bit belongs to one RF sample in this source word. No pulse
 // stretcher or extra pipeline stage is used; zero crossings do not matter.
 assign step_ce=!clear_meta && !fault;
 assign busy=(|sink_meta[1:0]);
 assign word_complete=(|sink_valid) && (ALWAYS_VALID_SOURCE?(&sink_ready):!(|(sink_valid & ~sink_ready))) && !clear_meta && !fault;
 assign tail_complete=word_complete && source_meta[1:0]==0;
 always @(posedge clk or negedge resetn)begin
  if(!resetn)begin clear_seed<=4'hf;clear_local<=32'hffffffff;clear_meta<=1;end
  else begin
   clear_seed<={4{sync_clear}};
   if(LOCAL_CLEAR_TREE)begin
    for(integer g=0;g<32;g=g+1)clear_local[g]<=clear_seed[g/8];
    clear_meta<=clear_seed[0];
   end else begin clear_local<={32{sync_clear}};clear_meta<=sync_clear;end
  end
 end
 always @(posedge clk or negedge resetn)begin
  if(!resetn)begin sink_valid<=0;sink_meta<=0;fault<=0;end
  else if(clear_meta)begin sink_valid<=0;sink_meta<=0;fault<=0;end
  else if(fault || stalled)begin sink_valid<=0;sink_meta<=0;fault<=1;end
  else begin sink_valid<={4{source_valid}};sink_meta<=source_meta;end
 end
 // No combinational guard/reset mux remains between these flops and RFDC.
 // Each 64-bit group holds aligned copies of the CURRENT sink state. Those
 // copies make the wide clear mux local; TREADY itself is never registered.
 generate for(genvar g=0;g<32;g=g+1)begin:g_output
  (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg wave_local;
  (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg [1:0] valid_local;
  (* KEEP="TRUE", DONT_TOUCH="TRUE" *) reg fault_local;
  wire stalled_local=wave_local && (ALWAYS_VALID_SOURCE?!(&sink_ready):
    ((valid_local[0] && !(sink_ready[0] && sink_ready[2] && sink_ready[4] && sink_ready[6])) ||
     (valid_local[1] && !(sink_ready[1] && sink_ready[3] && sink_ready[5] && sink_ready[7]))));
  always @(posedge clk or negedge resetn)begin
   if(!resetn)begin wave_local<=0;valid_local<=0;fault_local<=0;end
   else if(clear_local[g])begin wave_local<=0;valid_local<=0;fault_local<=0;end
   else if(fault_local || stalled_local)begin wave_local<=0;valid_local<=0;fault_local<=1;end
   else begin wave_local<=|source_meta[1:0];valid_local<=source_valid;fault_local<=0;end
  end
  always @(posedge clk)begin
   if(clear_local[g] || fault_local || stalled_local ||
           !source_valid[(g/4)%2] || applied_source_zero[g])sink_data[g*64+:64]<=0;
   else if(TILE0_TRIGGER && g<8)begin
    for(integer lane=0;lane<4;lane=lane+1)
     sink_data[g*64+lane*16+:16]<=source_gate[g*4+lane]?16'h4000:16'h0000;
   end
   else sink_data[g*64+:64]<=LOCAL_TILE_DATA?source_tile_data[g*64+:64]:source_data[(g%8)*64+:64];
  end
 end endgenerate
endmodule
`default_nettype wire
