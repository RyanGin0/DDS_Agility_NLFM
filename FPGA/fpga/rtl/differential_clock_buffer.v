`timescale 1ns / 1ps
// LVDS reference input buffer followed by a global clock buffer.
module differential_clock_buffer(
clk_in_p,
clk_in_n,
clk);

input clk_in_p;
input clk_in_n;
output clk;

wire clk_ibuf_s;

IBUFGDS
	#(
	.DIFF_TERM("TRUE"),
	.IBUF_LOW_PWR("TRUE"),
	.IOSTANDARD ("LVDS_18"))
		i_rx_clk_ibuf(
		.I(clk_in_p),
		.IB(clk_in_n),
		.O (clk_ibuf_s));
		
BUFG i_clk_gbuf (
.I(clk_ibuf_s),
.O(clk));

endmodule
