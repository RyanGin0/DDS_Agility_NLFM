`timescale 1ns / 1ps

// Pack the 50-bit probe for the system-status ILA.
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

