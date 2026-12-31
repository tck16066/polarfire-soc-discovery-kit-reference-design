// ============================================================================
// capture_cdc_raw10.v — MIPI RAW10 fixed-width specialization of capture_cdc.
//
// Bakes in the capture-path parameterisation so SmartDesign can instantiate a
// CDC without a parameter-override mechanism (sd_instantiate_hdl_core has no
// reliable Tcl syntax for HDL-core parameters):
//   DATA_W=10   one RAW10 pixel per TDATA beat (G_NUM_OF_PIXELS:1)
//   KEEP_W=2    TKEEP = ceil(10/8) = 2 bits
//   USER_W=16   decoder TUSER sideband ([0]=SOF, [3]=frame-valid)
//   FIFO_DEPTH=256
//
// Keeps capture_cdc.v generic (its own TBs drive explicit parameters); this
// wrapper is the only instantiation the fabric uses. Pure Verilog-2001.
// ============================================================================
`default_nettype none

module capture_cdc_raw10 (
    // Write side — decoder / PIXEL_CLOCK_I domain
    input  wire        wclk,
    input  wire        wrst_n,
    input  wire        wr_en,      // decoder TVALID: push this beat
    input  wire [9:0]  wdata,      // decoder TDATA (RAW10 pixel)
    input  wire [1:0]  wkeep,      // decoder TKEEP
    input  wire        wlast,      // decoder TLAST (carried; mode 2 ignores)
    input  wire [15:0] wuser,      // decoder TUSER (framing sideband)
    output wire        wfull,      // FIFO full (overflow indicator)

    // Read side — capture_packer / frame_writer / ACLK domain
    input  wire        rclk,
    input  wire        rrst_n,
    output wire [9:0]  rdata,
    output wire [1:0]  rkeep,
    output wire        rlast,
    output wire [15:0] ruser,
    output wire        rvalid,     // = ~rempty: a beat is present
    output wire        rempty
);

    capture_cdc #(
        .DATA_W     (10),
        .KEEP_W     (2),
        .USER_W     (16),
        .FIFO_DEPTH (256)
    ) u_cdc (
        .wclk   (wclk),
        .wrst_n (wrst_n),
        .wr_en  (wr_en),
        .wdata  (wdata),
        .wkeep  (wkeep),
        .wlast  (wlast),
        .wuser  (wuser),
        .wfull  (wfull),
        .rclk   (rclk),
        .rrst_n (rrst_n),
        .rdata  (rdata),
        .rkeep  (rkeep),
        .rlast  (rlast),
        .ruser  (ruser),
        .rvalid (rvalid),
        .rempty (rempty)
    );

endmodule

`default_nettype wire