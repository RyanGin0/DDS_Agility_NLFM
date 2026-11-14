`timescale 1ns / 1ps

// 100 MHz supervisor for clocks and RFDC status that originate in other
// clock domains. The two-stage synchronizer makes the signals safe to probe;
// counters and sticky flags retain sparse heartbeat/SYSREF events for ILA.
module system_status_monitor (
    input  wire        clk100,
    input  wire        resetn,
    input  wire        clk_wiz_locked_async,
    input  wire        heartbeat_async,
    input  wire        da_resetn_async,
    input  wire        dac3_pll_lock_async,
    input  wire        dac3_powerup_async,
    input  wire [3:0]  dac3_status_async,
    input  wire        sysref_dac_async,
    (* MARK_DEBUG = "TRUE", KEEP = "TRUE" *) output wire [9:0]  dbg_status,
    (* MARK_DEBUG = "TRUE", KEEP = "TRUE" *) output reg  [15:0] dbg_heartbeat_edges,
    (* MARK_DEBUG = "TRUE", KEEP = "TRUE" *) output reg  [15:0] dbg_sysref_edges,
    (* MARK_DEBUG = "TRUE", KEEP = "TRUE" *) output reg  [7:0]  dbg_sticky
);

    wire [9:0] async_status = {
        sysref_dac_async,
        dac3_status_async,
        dac3_powerup_async,
        dac3_pll_lock_async,
        da_resetn_async,
        heartbeat_async,
        clk_wiz_locked_async
    };

    (* ASYNC_REG = "TRUE" *) reg [9:0] status_meta;
    (* ASYNC_REG = "TRUE" *) reg [9:0] status_sync;
    reg heartbeat_previous;
    reg sysref_previous;

    assign dbg_status = status_sync;

    always @(posedge clk100 or negedge resetn) begin
        if (!resetn) begin
            status_meta         <= 10'b0;
            status_sync         <= 10'b0;
            heartbeat_previous  <= 1'b0;
            sysref_previous     <= 1'b0;
            dbg_heartbeat_edges <= 16'b0;
            dbg_sysref_edges    <= 16'b0;
            dbg_sticky          <= 8'b0;
        end else begin
            status_meta <= async_status;
            status_sync <= status_meta;

            heartbeat_previous <= status_sync[1];
            sysref_previous    <= status_sync[9];

            if (status_sync[1] != heartbeat_previous) begin
                dbg_heartbeat_edges <= dbg_heartbeat_edges + 1'b1;
                dbg_sticky[4] <= 1'b1;
            end
            if (status_sync[9] && !sysref_previous) begin
                dbg_sysref_edges <= dbg_sysref_edges + 1'b1;
                dbg_sticky[0] <= 1'b1;
            end
            if (status_sync[3])
                dbg_sticky[1] <= 1'b1;
            if (status_sync[4])
                dbg_sticky[2] <= 1'b1;
            if (status_sync[0])
                dbg_sticky[3] <= 1'b1;
            if (|status_sync[8:5])
                dbg_sticky[5] <= 1'b1;
        end
    end

endmodule
