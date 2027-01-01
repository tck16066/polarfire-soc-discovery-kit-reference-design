// ============================================================================
// capture_cdc_raw10.v — MIPI CSI-2 raw capture clock-domain crossing.
//
// The decoder (mipicsi2rxdecoderPF 6.0.0, G_FORMAT=1, DS50003472 v6.0) emits an
// AXI4-Stream on PIXEL_CLOCK_I whose bus geometry is fixed by the core
// generator, NOT by G_NUM_OF_PIXELS/G_DATAWIDTH_MAX:
//
//   TDATA_O  [63:0]   one RAW10 pixel per beat, in TDATA_O[9:0]
//                     (UG §6.3 Example B: Maximum Datawidth = 10 -> pixel 0
//                      occupies the LSB slot [9:0], fully packed, no zero pad)
//   TKEEP_O  [7:0]    tied all-ones by the core (UG Table 5-4)
//   TSTRB_O  [7:0]    tied all-ones by the core (unused at the sink)
//   TLAST_O  1        last transfer of each line
//   TUSER_O  [3:0]    [0]=Start of Frame, [3]=frame valid (VC1)
//   TVALID_O 1        data valid; there is NO TREADY_I (source-synchronous)
//
// This wrapper bakes in that geometry so SmartDesign can instantiate the CDC
// with zero parameters (sd_instantiate_hdl_core has no reliable Tcl syntax for
// HDL-core parameter overrides) and narrows the read side to what
// capture_packer consumes:
//
//   write side  DATA_W=64, KEEP_W=8, USER_W=4   (the decoder's own beat)
//   read side   rdata[9:0]  = TDATA_O[9:0]      (the RAW10 pixel)
//               ruser[15:0] = {12'b0, TUSER_O[3:0]}
//               rkeep[7:0], rlast, rvalid, rempty
//
// capture_cdc.v stays generic (its own TBs drive explicit parameters); this
// wrapper is the only CDC instantiation the fabric uses. Pure Verilog-2001.
// ============================================================================
`default_nettype none

module capture_cdc_raw10 (
    // Write side — decoder / PIXEL_CLOCK_I domain
    input  wire        wclk,
    input  wire        wrst_n,
    input  wire        wr_en,      // decoder TVALID_O: push this beat
    input  wire [63:0] wdata,      // decoder TDATA_O (pixel in [9:0])
    input  wire [7:0]  wkeep,      // decoder TKEEP_O
    input  wire        wlast,      // decoder TLAST_O (carried; mode 2 ignores)
    input  wire [3:0]  wuser,      // decoder TUSER_O ([0]=SOF, [3]=frame valid)
    output wire        wfull,      // FIFO full (overflow indicator)

    // Read side — capture_packer / frame_writer / ACLK domain
    input  wire        rclk,
    input  wire        rrst_n,
    output wire [9:0]  rdata,      // RAW10 pixel (from TDATA_O[9:0])
    output wire [7:0]  rkeep,
    output wire        rlast,
    output wire [15:0] ruser,      // {12'b0, TUSER_O[3:0]}
    output wire        rvalid,     // = ~rempty: a pixel beat is present
    output wire        rempty
);

    wire [63:0] f_rdata;
    wire [7:0]  f_rkeep;
    wire        f_rlast;
    wire [3:0]  f_ruser;
    wire        f_rvalid;
    wire        f_rempty;

    // ---------------------------------------------------------------
    // SOF capture (decoder TUSER_O[0]).
    //
    // The decoder's sideband can pulse while TVALID_O is LOW (the FS short
    // packet is decoded during blanking).  The plain per-beat wuser path only
    // writes when wr_en (= TVALID_O), so such a pulse is lost.  Catch a rising
    // edge of wuser[0] at any wclk cycle, remember it, and attach it to the
    // next beat actually written into the FIFO.
    // ---------------------------------------------------------------
    reg  sof_w_d;
    reg  sof_pend_w;
    wire sof_rise = wuser[0] & ~sof_w_d;
    always @(posedge wclk or negedge wrst_n) begin
        if (!wrst_n) begin
            sof_w_d    <= 1'b0;
            sof_pend_w <= 1'b0;
        end else begin
            sof_w_d <= wuser[0];
            if (wr_en && (sof_rise || sof_pend_w))
                sof_pend_w <= 1'b0;
            else if (sof_rise)
                sof_pend_w <= 1'b1;
        end
    end
    wire [3:0] wuser_eff = {wuser[3:1], (sof_rise | sof_pend_w)};

    capture_cdc #(
        .DATA_W     (64),
        .KEEP_W     (8),
        .USER_W     (4),
        .FIFO_DEPTH (256)
    ) u_cdc (
        .wclk   (wclk),
        .wrst_n (wrst_n),
        .wr_en  (wr_en),
        .wdata  (wdata),
        .wkeep  (wkeep),
        .wlast  (wlast),
        .wuser  (wuser_eff),
        .wfull  (wfull),
        .rclk   (rclk),
        .rrst_n (rrst_n),
        .rdata  (f_rdata),
        .rkeep  (f_rkeep),
        .rlast  (f_rlast),
        .ruser  (f_ruser),
        .rvalid (f_rvalid),
        .rempty (f_rempty)
    );

    assign rdata  = f_rdata[9:0];
    assign rkeep  = f_rkeep;
    assign rlast  = f_rlast;
    assign ruser  = {12'b0, f_ruser};
    assign rvalid = f_rvalid;
    assign rempty = f_rempty;

endmodule

`default_nettype wire
