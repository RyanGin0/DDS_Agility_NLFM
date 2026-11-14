`timescale 1ns/1ps
`default_nettype none
// Vivado IPI module references require a Verilog top; the core is SystemVerilog.
module rf_trigger_gpio_adapter #(parameter integer PULSE_CYCLES=4) (
 (* X_INTERFACE_INFO="xilinx.com:signal:clock:1.0 clk CLK", X_INTERFACE_PARAMETER="XIL_INTERFACENAME clk, ASSOCIATED_RESET resetn, FREQ_HZ 400000000" *) input wire clk,
 (* X_INTERFACE_INFO="xilinx.com:signal:reset:1.0 resetn RST", X_INTERFACE_PARAMETER="XIL_INTERFACENAME resetn, POLARITY ACTIVE_LOW" *) input wire resetn,
 input wire [191:0] debug_trace,
 output wire trigger_sample,
 (* X_INTERFACE_INFO="xilinx.com:interface:gpio:1.0 pad0 TRI_I" *) input wire pad0_i,
 (* X_INTERFACE_INFO="xilinx.com:interface:gpio:1.0 pad1 TRI_I" *) input wire pad1_i,
 (* X_INTERFACE_INFO="xilinx.com:interface:gpio:1.0 pad0 TRI_O" *) output wire pad0_o,
 (* X_INTERFACE_INFO="xilinx.com:interface:gpio:1.0 pad0 TRI_T" *) output wire pad0_t,
 (* X_INTERFACE_INFO="xilinx.com:interface:gpio:1.0 pad1 TRI_O" *) output wire pad1_o,
 (* X_INTERFACE_INFO="xilinx.com:interface:gpio:1.0 pad1 TRI_T" *) output wire pad1_t
);
 assign trigger_sample=pad0_i;
 rf_envelope_gpio #(.PULSE_CYCLES(PULSE_CYCLES)) u_marker (
  .clk(clk),.resetn(resetn),.debug_trace(debug_trace),
  .legacy0_o(1'b0),.legacy0_t(1'b0),
  .legacy1_o(1'b0),.legacy1_t(1'b0),
  .pad0_i(pad0_i),.pad1_i(pad1_i),
  .legacy0_i(),.legacy1_i(),
  .pad0_o(pad0_o),.pad0_t(pad0_t),.pad1_o(pad1_o),.pad1_t(pad1_t)
 );
endmodule
`default_nettype wire
