`timescale 1ns/1ps
`default_nettype none
module rf_envelope_gpio #(parameter integer PULSE_CYCLES=4) (
 input wire clk,resetn,input wire [191:0] debug_trace,
 input wire legacy0_o,legacy0_t,legacy1_o,legacy1_t,pad0_i,pad1_i,
 output wire legacy0_i,legacy1_i,pad0_o,pad0_t,pad1_o,pad1_t
);
 // Retain the BD parameter for existing project compatibility. Envelope
 // duration is defined by RF validity; PULSE_CYCLES no longer stretches it.
 // The device's HDIO output FF cannot meet the actual 2.5 ns clock period.
 // Use a fabric FF at the same logical acceptance edge, with no added stage.
 (* IOB="FALSE" *) reg marker_q;
 (* ASYNC_REG="TRUE" *) reg [2:0] reset_sync;
 always @(posedge clk or negedge resetn)begin
  if(!resetn)reset_sync<=0;else reset_sync<={reset_sync[1:0],1'b1};
 end
 assign legacy0_i=pad0_i;assign legacy1_i=pad1_i;
 assign pad0_o=0;assign pad0_t=1;assign pad1_t=0;
 assign pad1_o=marker_q;
 // debug[190] is the accepted RF envelope before this edge, for either channel.
 // A clean physical reset and a dedicated output flop avoid a fabric gate
 // between the output register and the pad.
 always @(posedge clk or negedge reset_sync[2])begin
  if(!reset_sync[2])marker_q<=0;
  else marker_q<=debug_trace[190];
 end
endmodule
`default_nettype wire
