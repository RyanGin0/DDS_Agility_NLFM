`timescale 1ns/1ps
`default_nettype none
// Reset round-trip handshake establishes a shared session across both clock domains.
// Either independent reset invalidates both command endpoints before replay.
module clock_domain_session (
 input wire s_axi_aclk,s_axi_aresetn,wave_clk,wave_aresetn,
 output wire axi_resetn,wave_resetn,axi_protocol_ready,wave_protocol_ready
);


    wire wave_reset_active_axi;
    wire axi_reset_active_wave;
    wire wave_reset_roundtrip_wave;
    wire axi_reset_roundtrip_axi;
    wire wave_epoch_not_ready_axi;
    wire axi_epoch_not_ready_wave;
    wire wave_public_resetn_axi;
    wire axi_public_resetn_wave;
    logic wave_reset_seen_wave;
    logic axi_reset_seen_axi;
    logic wave_local_epoch_ready;
    logic axi_local_epoch_ready;

    xpm_cdc_async_rst #(
        .DEST_SYNC_FF   (4),
        .INIT_SYNC_FF   (1),
        .RST_ACTIVE_HIGH(0)
    ) u_axi_local_reset_sync (
        .src_arst (s_axi_aresetn),
        .dest_clk (s_axi_aclk),
        .dest_arst(axi_resetn)
    );

    xpm_cdc_async_rst #(
        .DEST_SYNC_FF   (4),
        .INIT_SYNC_FF   (1),
        .RST_ACTIVE_HIGH(0)
    ) u_wave_local_reset_sync (
        .src_arst (wave_aresetn),
        .dest_clk (wave_clk),
        .dest_arst(wave_resetn)
    );

    // Wave/session public outputs drop immediately for either external reset.
    // AXI bus responses are local-reset-only in ABI v2. Give each remote reset
    // its own direct XPM asynchronous
    // assertion/local synchronous release path.  These two signals are only
    // output masks; mailbox state still consumes the remote reset through the
    // synchronous epoch path below.  No two reset sources are LUT-combined.
    xpm_cdc_async_rst #(
        .DEST_SYNC_FF   (4),
        .INIT_SYNC_FF   (1),
        .RST_ACTIVE_HIGH(0)
    ) u_wave_reset_public_mask_axi (
        .src_arst (wave_aresetn),
        .dest_clk (s_axi_aclk),
        .dest_arst(wave_public_resetn_axi)
    );

    xpm_cdc_async_rst #(
        .DEST_SYNC_FF   (4),
        .INIT_SYNC_FF   (1),
        .RST_ACTIVE_HIGH(0)
    ) u_axi_reset_public_mask_wave (
        .src_arst (s_axi_aresetn),
        .dest_clk (wave_clk),
        .dest_arst(axi_public_resetn_wave)
    );

    xpm_cdc_sync_rst #(
        .DEST_SYNC_FF  (4),
        .INIT          (1),
        .INIT_SYNC_FF  (1),
        .SIM_ASSERT_CHK(0)
    ) u_wave_reset_to_axi (
        // Retain the reset request until its assertion has made the round
        // trip. A stopped destination clock must not miss a short local reset.
        .src_rst (!wave_resetn || !wave_reset_seen_wave),
        .dest_clk(s_axi_aclk),
        .dest_rst(wave_reset_active_axi)
    );

    xpm_cdc_sync_rst #(
        .DEST_SYNC_FF  (4),
        .INIT          (1),
        .INIT_SYNC_FF  (1),
        .SIM_ASSERT_CHK(0)
    ) u_axi_reset_to_wave (
        .src_rst (!axi_resetn || !axi_reset_seen_axi),
        .dest_clk(wave_clk),
        .dest_rst(axi_reset_active_wave)
    );

    // Return each synchronized reset level to its originating domain.  The
    // origin does not reopen its protocol epoch until it has observed both
    // assertion and deassertion of this round trip.  This is what prevents a
    // locally reset XPM pulse destination from comparing against an old
    // source toggle before that source endpoint has also been reset.
    xpm_cdc_sync_rst #(
        .DEST_SYNC_FF  (4),
        .INIT          (1),
        .INIT_SYNC_FF  (1),
        .SIM_ASSERT_CHK(0)
    ) u_wave_reset_roundtrip (
        .src_rst (wave_reset_active_axi),
        .dest_clk(wave_clk),
        .dest_rst(wave_reset_roundtrip_wave)
    );

    xpm_cdc_sync_rst #(
        .DEST_SYNC_FF  (4),
        .INIT          (1),
        .INIT_SYNC_FF  (1),
        .SIM_ASSERT_CHK(0)
    ) u_axi_reset_roundtrip (
        .src_rst (axi_reset_active_wave),
        .dest_clk(s_axi_aclk),
        .dest_rst(axi_reset_roundtrip_axi)
    );

    always_ff @(posedge wave_clk or negedge wave_resetn) begin
        if (!wave_resetn) begin
            wave_reset_seen_wave   <= 1'b0;
            wave_local_epoch_ready <= 1'b0;
        end else if (!wave_local_epoch_ready) begin
            if (wave_reset_roundtrip_wave)
                wave_reset_seen_wave <= 1'b1;
            else if (wave_reset_seen_wave)
                wave_local_epoch_ready <= 1'b1;
        end
    end

    always_ff @(posedge s_axi_aclk or negedge axi_resetn) begin
        if (!axi_resetn) begin
            axi_reset_seen_axi   <= 1'b0;
            axi_local_epoch_ready <= 1'b0;
        end else if (!axi_local_epoch_ready) begin
            if (axi_reset_roundtrip_axi)
                axi_reset_seen_axi <= 1'b1;
            else if (axi_reset_seen_axi)
                axi_local_epoch_ready <= 1'b1;
        end
    end

    // Cross the completed local-epoch state as a reset/not-ready level.  Both
    // sides therefore keep all XPM pulse endpoints and public handshakes in
    // reset until the reset round trip has completed in the reset domain.
    xpm_cdc_sync_rst #(
        .DEST_SYNC_FF  (4),
        .INIT          (1),
        .INIT_SYNC_FF  (1),
        .SIM_ASSERT_CHK(0)
    ) u_wave_epoch_ready_to_axi (
        .src_rst (~wave_local_epoch_ready),
        .dest_clk(s_axi_aclk),
        .dest_rst(wave_epoch_not_ready_axi)
    );

    xpm_cdc_sync_rst #(
        .DEST_SYNC_FF  (4),
        .INIT          (1),
        .INIT_SYNC_FF  (1),
        .SIM_ASSERT_CHK(0)
    ) u_axi_epoch_ready_to_wave (
        .src_rst (~axi_local_epoch_ready),
        .dest_clk(wave_clk),
        .dest_rst(axi_epoch_not_ready_wave)
    );

    assign axi_protocol_ready  = axi_resetn && axi_local_epoch_ready &&
                               !wave_reset_active_axi &&
                               !wave_epoch_not_ready_axi && wave_public_resetn_axi;
    assign wave_protocol_ready = wave_resetn && wave_local_epoch_ready &&
                               !axi_reset_active_wave &&
                               !axi_epoch_not_ready_wave && axi_public_resetn_wave;
endmodule
`default_nettype wire
