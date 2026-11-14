`timescale 1ns / 1ps

// Pure wiring used to present one deterministic-width data probe to each BD
// ILA.  The 400 MHz ILA uses dbg_ch_en directly as a separate, narrow
// trigger-only probe so its 382-bit data bus does not infer a critical-width
// trigger comparator.
module supervisor_debug_signals (
    input  wire [9:0]  dbg_status,
    input  wire [15:0] dbg_heartbeat_edges,
    input  wire [15:0] dbg_sysref_edges,
    input  wire [7:0]  dbg_sticky,
    output wire [49:0] dbg_bus
);

    assign dbg_bus = {dbg_sticky, dbg_sysref_edges,
                      dbg_heartbeat_edges, dbg_status};

endmodule

