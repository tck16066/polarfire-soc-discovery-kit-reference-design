`timescale 1ns/1ps
`default_nettype none

// capture_cdc.v
//
// Clock-domain crossing for the MIPI CSI-2 capture path (decoder -> frame_writer).
//
// The decoder (G_FORMAT=1) emits an AXI4-Stream in the PIXEL_CLOCK_I domain with
// no TREADY: it is source-synchronous and expects a continuously-ready sink.
// frame_writer runs on a single ACLK and must never back-pressure the stream.
// This module is a true dual-clock elastic FIFO sitting between them: beats are
// pushed on the decoder's TVALID in PIXEL_CLOCK_I and re-timed onto ACLK for
// frame_writer, which consumes every beat (rden = ~rempty) because it never
// back-pressures.
//
// Sideband {TKEEP, TLAST, TUSER} ride along per beat. TUSER is passed through
// UNCHANGED so frame_writer's BOUNDARY_MODE=2 boundary detection (SOF = TUSER[0],
// EOF = falling edge of delayed TUSER[3]) sees the decoder's original framing.
//
// CDC method: binary pointers are converted to Gray code, crossed through
// two-flop synchronizers, and compared to derive conservative full/empty.
//   - empty (read domain):  rptr_gray == wptr_gray_s2
//   - full  (write domain): wptr_gray == {~rptr_gray_s2[MSB:MSB-1], rptr_gray_s2[..]}
// Both flags are combinational from REGISTERED pointers/synchronizers, so there
// is no combinational loop through the write/read enable. Conservative empty
// (deasserts only after the synchronized write pointer is seen) means the reader
// never consumes a beat that has not been committed.
//
// Assumes FIFO_DEPTH >= 4 (PTR_W >= 3) so the Gray full comparison is well-formed.
// Memory is written on wclk and read combinationally on raddr (distributed/dual-port
// RAM), matching the single-clock FIFO style already used in frame_writer.v.

module capture_cdc #(
    parameter integer DATA_W     = 64,
    parameter integer KEEP_W     = 8,
    parameter integer USER_W     = 16,
    parameter integer FIFO_DEPTH = 256
) (
    // Write side — decoder / PIXEL_CLOCK_I domain
    input  wire              wclk,
    input  wire              wrst_n,     // async reset, synchronized to wclk upstream
    input  wire              wr_en,      // decoder TVALID: push this beat
    input  wire [DATA_W-1:0] wdata,      // decoder TDATA
    input  wire [KEEP_W-1:0] wkeep,      // decoder TKEEP
    input  wire              wlast,      // decoder TLAST (unused by mode 2, carried)
    input  wire [USER_W-1:0] wuser,      // decoder TUSER (framing — passed through)
    output wire              wfull,      // FIFO full (overflow indicator; should not assert)

    // Read side — frame_writer / ACLK domain
    input  wire              rclk,
    input  wire              rrst_n,     // async reset, synchronized to rclk upstream
    output wire [DATA_W-1:0] rdata,
    output wire [KEEP_W-1:0] rkeep,
    output wire              rlast,
    output wire [USER_W-1:0] ruser,
    output wire              rvalid,     // = ~rempty: a beat is present for frame_writer
    output wire              rempty
);
    localparam integer ENTRY_W = DATA_W + KEEP_W + 1 + USER_W;
    localparam integer ADDR_W  = (FIFO_DEPTH <= 1) ? 1 : $clog2(FIFO_DEPTH);
    localparam integer PTR_W   = ADDR_W + 1;   // extra bit distinguishes full from empty

    // Entry memory: {USER, LAST, KEEP, DATA}
    reg [ENTRY_W-1:0] mem [0:FIFO_DEPTH-1];

    // ---------------- write domain ----------------
    reg [PTR_W-1:0] wptr_bin;
    reg [PTR_W-1:0] wptr_gray;
    reg [PTR_W-1:0] rptr_gray_s1, rptr_gray_s2;   // read Gray pointer -> write domain

    wire            push       = wr_en & ~wfull;
    wire [PTR_W-1:0] wptr_bin_next  = wptr_bin + push;
    wire [PTR_W-1:0] wptr_gray_next = (wptr_bin_next >> 1) ^ wptr_bin_next;
    wire [ADDR_W-1:0] waddr = wptr_bin[ADDR_W-1:0];

    // full: current write Gray pointer == read Gray pointer (synced) with top 2 bits flipped
    wire [PTR_W-1:0] rfull_cmp = {~rptr_gray_s2[PTR_W-1:PTR_W-2], rptr_gray_s2[PTR_W-3:0]};
    assign wfull = (wptr_gray == rfull_cmp);

    always @(posedge wclk or negedge wrst_n) begin
        if (!wrst_n) begin
            wptr_bin     <= {PTR_W{1'b0}};
            wptr_gray    <= {PTR_W{1'b0}};
            rptr_gray_s1 <= {PTR_W{1'b0}};
            rptr_gray_s2 <= {PTR_W{1'b0}};
        end else begin
            wptr_bin     <= wptr_bin_next;
            wptr_gray    <= wptr_gray_next;
            rptr_gray_s1 <= rptr_gray;
            rptr_gray_s2 <= rptr_gray_s1;
        end
    end

    always @(posedge wclk) begin
        if (push)
            mem[waddr] <= {wuser, wlast, wkeep, wdata};
    end

    // ---------------- read domain ----------------
    reg [PTR_W-1:0] rptr_bin;
    reg [PTR_W-1:0] rptr_gray;
    reg [PTR_W-1:0] wptr_gray_s1, wptr_gray_s2;   // write Gray pointer -> read domain

    wire            rden           = ~rempty;      // frame_writer never back-pressures
    wire [PTR_W-1:0] rptr_bin_next  = rptr_bin + rden;
    wire [PTR_W-1:0] rptr_gray_next = (rptr_bin_next >> 1) ^ rptr_bin_next;
    wire [ADDR_W-1:0] raddr = rptr_bin[ADDR_W-1:0];

    // empty: read Gray pointer == write Gray pointer (synced)
    assign rempty = (rptr_gray == wptr_gray_s2);
    assign rvalid = ~rempty;

    always @(posedge rclk or negedge rrst_n) begin
        if (!rrst_n) begin
            rptr_bin     <= {PTR_W{1'b0}};
            rptr_gray    <= {PTR_W{1'b0}};
            wptr_gray_s1 <= {PTR_W{1'b0}};
            wptr_gray_s2 <= {PTR_W{1'b0}};
        end else begin
            rptr_bin     <= rptr_bin_next;
            rptr_gray    <= rptr_gray_next;
            wptr_gray_s1 <= wptr_gray;
            wptr_gray_s2 <= wptr_gray_s1;
        end
    end

    // combinational read (distributed / dual-port RAM), frame_writer gates on rvalid
    wire [ENTRY_W-1:0] rentry = mem[raddr];
    assign {ruser, rlast, rkeep, rdata} = rentry;

endmodule
`default_nettype wire
