`timescale 1ns/1ps
`default_nettype none

// capture_packer.v
//
// Width adapter + framing re-timer for the MIPI CSI-2 RX decoder capture path.
//
// The decoder (G_FORMAT=1, AXI-4 Stream, DS50003472 v6.0) emits ONE 10-bit
// RAW10 pixel per PIXEL_CLOCK (TDATA_O = G_NUM_OF_PIXELS(1) * width(10)).
// frame_writer wants 64-bit beats.  This module bridges the two with the
// standard MIPI CSI-2 RAW10 (DT 0x2B) packing: 4 pixels -> 5 bytes.
//
//   byte0 = P0[9:2]              (upper 8 bits of the four pixels ...)
//   byte1 = P1[9:2]
//   byte2 = P2[9:2]
//   byte3 = P3[9:2]
//   byte4 = {P3[1:0],P2[1:0],P1[1:0],P0[1:0]}   (... lower 2 bits, one byte)
//
// 8 stream bytes -> one 64-bit beat, little-endian (stream byte k lands in
// TDATA_O[8*k +: 8], so byte 0 is the lowest DDR address).  A 5-byte group and
// an 8-byte beat share no common divisor below 40 bytes, so a circular byte
// FIFO absorbs the misalignment; for OV5647 FULL (2592 px/line) a line is 3240
// bytes = 405 whole beats and a frame is 6,298,560 bytes = 787,320 whole beats,
// so every beat is full (TKEEP=8'hFF) with no partial tail.
//
// CLOCK DOMAIN / FRAMING:
//   Instantiate on ACLK, AFTER capture_cdc has crossed the pixel beats from
//   PIXEL_CLOCK_I.  frame_writer BOUNDARY_MODE=2 samples TUSER_I[0] (SOF) and
//   the falling edge of delayed TUSER_I[3] (frame-valid) EVERY clock, so
//   frame-valid must arrive as a held level, not a per-beat sideband that goes
//   stale during frame blanking.  This module therefore REGENERATES framing:
//     - TUSER_O[0] pulses on the first packed beat of each frame (SOF), and
//     - TUSER_O[3] is a held frame-valid level: set at SOF, cleared once
//       PIXELS_PER_FRAME pixels have been counted AND the byte FIFO has fully
//       drained (the frame's last beat has left), producing one clean falling
//       edge per frame for the writer's EOF detector.
//   SOF re-synchronises the pixel counter every frame, so a glitched frame
//   cannot desynchronise the count permanently.  PIXELS_PER_FRAME defaults to
//   the OV5647 FULL mode (2592*1944); change it for another sensor mode.
//
// There is no TREADY on either side (the decoder is source-synchronous and the
// packer always accepts a pixel beat); a packed beat is offered whenever the
// byte FIFO holds >= 8 bytes.  Pair with capture_cdc for the pixel->ACLK
// crossing; drive frame_writer's TDATA_I/TKEEP_I/TLAST_I(=0)/TUSER_I/TVALID_I
// directly from the outputs (same ACLK domain).

module capture_packer #(
    parameter integer PIX_W            = 10,          // RAW10 pixel width
    parameter integer BYTE_FIFO_DEPTH  = 32,          // power of 2, > 8+5
    parameter integer PIXELS_PER_FRAME = 2592*1944    // OV5647 FULL default
) (
    input  wire              clk,          // ACLK
    input  wire              rst_n,        // active-low, sync to clk

    // Pixel beats from capture_cdc (ACLK domain, source-synchronous).
    input  wire [PIX_W-1:0]  TDATA_I,      // one RAW10 pixel
    input  wire              TVALID_I,
    input  wire [15:0]       TUSER_I,      // [0]=SOF from the decoder (re-sync)

    // Packed 64-bit beats to frame_writer (ACLK domain).
    output wire [63:0]       TDATA_O,
    output wire [7:0]        TKEEP_O,      // tied 8'hFF (all 8 bytes valid)
    output wire              TLAST_O,      // tied 0 (mode 2 ignores TLAST)
    output wire [15:0]       TUSER_O,      // [0]=SOF pulse, [3]=held frame-valid
    output wire              TVALID_O
);

    localparam integer PTR_W = $clog2(BYTE_FIFO_DEPTH);
    localparam integer CNT_W = $clog2(BYTE_FIFO_DEPTH + 1);
    localparam [CNT_W-1:0] CNT_5 = 5;
    localparam [CNT_W-1:0] CNT_8 = 8;

    // ---------------------------------------------------------------
    // Pixel accumulator: collect 4 pixels, then emit a 5-byte MIPI group.
    // ---------------------------------------------------------------
    reg [PIX_W-1:0] p0, p1, p2;            // first three pixels of the group
    reg [1:0]       pix_cnt;               // 0..3, index of next pixel slot
    wire            grp_valid = TVALID_I & (pix_cnt == 2'd3);  // 4th pixel now

    // MIPI RAW10 pack of the four pixels (P3 is the arriving beat).
    wire [PIX_W-1:0] P0 = p0;
    wire [PIX_W-1:0] P1 = p1;
    wire [PIX_W-1:0] P2 = p2;
    wire [PIX_W-1:0] P3 = TDATA_I;
    wire [7:0] gb0 = P0[9:2];
    wire [7:0] gb1 = P1[9:2];
    wire [7:0] gb2 = P2[9:2];
    wire [7:0] gb3 = P3[9:2];
    wire [7:0] gb4 = {P3[1:0], P2[1:0], P1[1:0], P0[1:0]};

    // ---------------------------------------------------------------
    // Circular byte FIFO (write 5 B/group, read 8 B/beat).
    // ---------------------------------------------------------------
    reg [7:0] mem [0:BYTE_FIFO_DEPTH-1];
    reg [PTR_W-1:0] wp, rp;
    reg [CNT_W-1:0] cnt;

    wire             emit     = (cnt >= CNT_8);       // a whole beat available
    wire [CNT_W-1:0] cnt_next = cnt
                             + (grp_valid ? CNT_5 : {CNT_W{1'b0}})
                             - (emit      ? CNT_8 : {CNT_W{1'b0}});

    // 8-byte beat assembled from the FIFO head (little-endian).
    wire [63:0] beat = { mem[(rp + 5'd7) & (BYTE_FIFO_DEPTH-1)],
                         mem[(rp + 5'd6) & (BYTE_FIFO_DEPTH-1)],
                         mem[(rp + 5'd5) & (BYTE_FIFO_DEPTH-1)],
                         mem[(rp + 5'd4) & (BYTE_FIFO_DEPTH-1)],
                         mem[(rp + 5'd3) & (BYTE_FIFO_DEPTH-1)],
                         mem[(rp + 5'd2) & (BYTE_FIFO_DEPTH-1)],
                         mem[(rp + 5'd1) & (BYTE_FIFO_DEPTH-1)],
                         mem[rp                          ] };

    // ---------------------------------------------------------------
    // Framing state.
    // ---------------------------------------------------------------
    wire             sof_in    = TVALID_I & TUSER_I[0];
    reg              frame_valid;        // held level -> TUSER_O[3]
    reg              sof_pending;        // first beat of this frame still to tag
    reg [31:0]       pix_in_frame;       // pixels counted since SOF
    reg              frame_done;         // PIXELS_PER_FRAME pixels received

    // Beat output register (registered for clean ACLK timing).
    reg [63:0] tdata_r;
    reg        tvalid_r;
    reg        sof_tag_r;

    assign TKEEP_O  = 8'hFF;
    assign TLAST_O  = 1'b0;
    assign TDATA_O  = tdata_r;
    assign TVALID_O = tvalid_r;
    assign TUSER_O  = {12'b0, frame_valid, 2'b0, sof_tag_r};  // [3]=valid [0]=SOF

    always @(posedge clk) begin
        if (~rst_n) begin
            p0 <= {PIX_W{1'b0}}; p1 <= {PIX_W{1'b0}}; p2 <= {PIX_W{1'b0}};
            pix_cnt      <= 2'd0;
            wp           <= {PTR_W{1'b0}};
            rp           <= {PTR_W{1'b0}};
            cnt          <= {CNT_W{1'b0}};
            frame_valid  <= 1'b0;
            sof_pending  <= 1'b0;
            pix_in_frame <= 32'd0;
            frame_done   <= 1'b0;
            tdata_r      <= 64'd0;
            tvalid_r     <= 1'b0;
            sof_tag_r    <= 1'b0;
        end else begin
            // ---- pixel accumulator + framing pixel count ----
            if (TVALID_I) begin
                case (pix_cnt)
                    2'd0: p0 <= TDATA_I;
                    2'd1: p1 <= TDATA_I;
                    2'd2: p2 <= TDATA_I;
                    default: ;              // 4th slot used combinationally as P3
                endcase
                pix_cnt <= (pix_cnt == 2'd3) ? 2'd0 : pix_cnt + 2'd1;

                if (sof_in) begin
                    pix_in_frame <= 32'd1;   // this beat is pixel #1 of a frame
                    frame_done   <= 1'b0;
                    sof_pending  <= 1'b1;    // tag the next emitted beat as SOF
                end else if (!frame_done) begin
                    pix_in_frame <= pix_in_frame + 32'd1;
                end
                if ((pix_in_frame == PIXELS_PER_FRAME-1) && !sof_in)
                    frame_done <= 1'b1;      // last pixel of the frame received
            end

            // ---- byte FIFO write (5 B per completed group) ----
            if (grp_valid) begin
                mem[wp                                ] <= gb0;
                mem[(wp + 5'd1) & (BYTE_FIFO_DEPTH-1) ] <= gb1;
                mem[(wp + 5'd2) & (BYTE_FIFO_DEPTH-1) ] <= gb2;
                mem[(wp + 5'd3) & (BYTE_FIFO_DEPTH-1) ] <= gb3;
                mem[(wp + 5'd4) & (BYTE_FIFO_DEPTH-1) ] <= gb4;
                wp <= (wp + 5'd5) & (BYTE_FIFO_DEPTH-1);
            end

            // ---- byte FIFO read / beat emit ----
            if (emit) begin
                rp        <= (rp + 5'd8) & (BYTE_FIFO_DEPTH-1);
                tdata_r   <= beat;
                tvalid_r  <= 1'b1;
                sof_tag_r <= sof_pending;    // tag the first beat of the frame
            end else begin
                tvalid_r  <= 1'b0;
                sof_tag_r <= 1'b0;   // SOF is a one-cycle pulse, coincident with TVALID_O
            end
            if (emit & sof_pending)
                sof_pending <= 1'b0;         // consumed by this beat's SOF tag

            cnt <= cnt_next;

            // ---- frame-valid level: fall once the frame is complete AND the
            //      FIFO has fully drained (last beat emitted), giving one clean
            //      falling edge per frame for the writer's EOF detector.  The
            //      frame_valid gate makes the fall one-shot: frame_done lingers
            //      high until the next SOF clears it, and without this gate a
            //      drained FIFO would re-fire the fall over the next frame's
            //      SOF rise (frame 2 would never become valid). ----
            if (frame_valid & frame_done & (cnt_next == {CNT_W{1'b0}}) & ~emit) begin
                frame_valid <= 1'b0;
            end else if (sof_in) begin
                frame_valid <= 1'b1;
            end
        end
    end

endmodule

`default_nettype wire