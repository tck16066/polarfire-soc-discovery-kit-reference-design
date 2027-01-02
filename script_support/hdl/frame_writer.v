`timescale 1ns/1ps
`default_nettype none

// frame_writer.v
//
// Standalone 8-slot frame ring writer for the MIPI CSI-2 RX decoder stream.
// The decoder stream has no TREADY.  Input beats are therefore accepted into
// an elastic FIFO; a full FIFO sets overflow and invalidates the active frame
// instead of silently claiming lossless capture.  The AXI4 master writes 64-bit
// INCR bursts to DDR.  The CSR slave is a 32-bit full-AXI register file.
//
// Boundary modes (parameter BOUNDARY_MODE):
//   0: frame_start_i / frame_end_i are explicit ACLK-domain strobes.  Start may
//      precede the first beat; end is aligned with the final beat (or may follow it).
//   1: Generic explicit stream framing: TUSER_I[0] on the first beat is SOF
//      and TLAST_I on the last beat is EOF.  This is not the MIPI decoder's
//      frame-boundary contract; TLAST is only a data-valid/line-end indication.
//   2: Decoder-like framing: TUSER_I[0] starts a frame and the falling edge of
//      TUSER_I[3] (delayed frame-valid) ends it.  TLAST is ignored in this mode.
//      All stream signals and ACLK must be in one clock domain; otherwise use
//      an explicit CDC before connecting the decoder's PIXEL_CLOCK_I domain.
//
// CSR map (32-bit registers):
//   0x00 CONTROL      bit0 enable (RW; reset 0)
//   0x04 BASE_LO      DDR base address bits 31:0 (RW)
//   0x08 BASE_HI      DDR base address bits 37:32 (RW, bits 5:0)
//   0x0C SLOT_SIZE    bytes per slot (RW; reset 8 MiB, must be nonzero/8-aligned)
//   0x10 STATUS       bit0 active, bit1 input_eof, bit2 fifo_empty,
//                     bit3 fifo_full, bit4 overflow, bit5 frame_invalid,
//                     bit6 protocol_error, bit7 axi_error, bit8 slot_error,
//                     bit9 frame_error, bit10 config_error (RO)
//   0x14 WRITE_INDEX  next slot to allocate (RO)
//   0x18 READ_INDEX   oldest valid slot (RO)
//   0x1C VALID_COUNT  completed frames currently in the ring, 0..8 (RO)
//   0x20 FRAME_COUNT  completed valid frames since reset (RO)
//   0x24 OVERWRITE_COUNT  oldest-frame overwrites since reset (RO)
//   0x28 ERROR_COUNT  error events since reset (RO)
//   0x2C LAST_FRAME_BYTES bytes written for the last valid frame (RO)
//   0x30 LAST_FRAME_SLOT slot of the last valid frame (RO)
//   0x34 FIFO_COUNT   input FIFO occupancy in beats (RO)
//   0x38 BOUNDARY_MODE read-only parameter (RO)
//
// Ring policy: a frame is allocated at SOF.  If all eight slots are valid at
// SOF, the oldest valid slot is retired and overwrite_count is incremented.
// A frame becomes valid only after its final AXI write response.  Invalid or
// aborted frames do not advance WRITE_INDEX or increase VALID_COUNT.

module frame_writer #(
    parameter integer BOUNDARY_MODE = 0,
    parameter integer FIFO_DEPTH = 256
) (
    input  wire        ACLK,
    input  wire        ARESETn,

    // Decoder AXI4-Stream input.  There is intentionally no TREADY output.
    input  wire [63:0] TDATA_I,
    input  wire [7:0]  TKEEP_I,
    input  wire        TLAST_I,
    input  wire [15:0] TUSER_I,
    input  wire        TVALID_I,
    input  wire        frame_start_i,
    input  wire        frame_end_i,

    // AXI4 master write channels (38-bit address, 64-bit data).
    output wire [7:0]  M_AWID,
    output wire [37:0] M_AWADDR,
    output wire [7:0]  M_AWLEN,
    output wire [2:0]  M_AWSIZE,
    output wire [1:0]  M_AWBURST,
    output wire        M_AWLOCK,
    output wire [3:0]  M_AWCACHE,
    output wire [2:0]  M_AWPROT,
    output wire [3:0]  M_AWQOS,
    output wire [3:0]  M_AWREGION,
    output wire        M_AWVALID,
    input  wire        M_AWREADY,
    output wire [0:0]  M_AWUSER,
    output wire [63:0] M_WDATA,
    output wire [7:0]  M_WSTRB,
    output wire        M_WLAST,
    output wire        M_WVALID,
    input  wire        M_WREADY,
    output wire [0:0]  M_WUSER,
    input  wire [7:0]  M_BID,
    input  wire [1:0]  M_BRESP,
    input  wire        M_BVALID,
    output wire        M_BREADY,
    output wire [0:0]  M_BUSER,

    // AXI4 master read channels are unused and tied off.
    output wire [7:0]  M_ARID,
    output wire [37:0] M_ARADDR,
    output wire [7:0]  M_ARLEN,
    output wire [2:0]  M_ARSIZE,
    output wire [1:0]  M_ARBURST,
    output wire        M_ARLOCK,
    output wire [3:0]  M_ARCACHE,
    output wire [2:0]  M_ARPROT,
    output wire [3:0]  M_ARQOS,
    output wire [3:0]  M_ARREGION,
    output wire        M_ARVALID,
    input  wire        M_ARREADY,
    output wire [0:0]  M_ARUSER,
    input  wire [7:0]  M_RID,
    input  wire [63:0] M_RDATA,
    input  wire [1:0]  M_RRESP,
    input  wire        M_RLAST,
    input  wire        M_RVALID,
    output wire        M_RREADY,
    output wire [0:0]  M_RUSER,

    // 32-bit full-AXI CSR slave.
    input  wire [7:0]  AWID,
    input  wire [31:0] AWADDR,
    input  wire [7:0]  AWLEN,
    input  wire [2:0]  AWSIZE,
    input  wire [1:0]  AWBURST,
    input  wire        AWLOCK,
    input  wire [3:0]  AWCACHE,
    input  wire [2:0]  AWPROT,
    input  wire [3:0]  AWQOS,
    input  wire [3:0]  AWREGION,
    input  wire        AWVALID,
    output wire        AWREADY,
    input  wire [0:0]  AWUSER,
    input  wire [31:0] WDATA,
    input  wire [3:0]  WSTRB,
    input  wire        WLAST,
    input  wire        WVALID,
    output wire        WREADY,
    input  wire [0:0]  WUSER,
    output wire [7:0]  BID,
    output wire [1:0]  BRESP,
    output wire        BVALID,
    input  wire        BREADY,
    output wire [0:0]  BUSER,
    input  wire [7:0]  ARID,
    input  wire [31:0] ARADDR,
    input  wire [7:0]  ARLEN,
    input  wire [2:0]  ARSIZE,
    input  wire [1:0]  ARBURST,
    input  wire        ARLOCK,
    input  wire [3:0]  ARCACHE,
    input  wire [2:0]  ARPROT,
    input  wire [3:0]  ARQOS,
    input  wire [3:0]  ARREGION,
    input  wire        ARVALID,
    output wire        ARREADY,
    input  wire [0:0]  ARUSER,
    output wire [7:0]  RID,
    output wire [31:0] RDATA,
    output wire [1:0]  RRESP,
    output wire        RLAST,
    output wire        RVALID,
    input  wire        RREADY,
    output wire [0:0]  RUSER
);

    localparam [7:0] REG_CONTROL       = 8'h00;
    localparam [7:0] REG_BASE_LO       = 8'h04;
    localparam [7:0] REG_BASE_HI       = 8'h08;
    localparam [7:0] REG_SLOT_SIZE     = 8'h0C;
    localparam [7:0] REG_STATUS        = 8'h10;
    localparam [7:0] REG_WRITE_INDEX   = 8'h14;
    localparam [7:0] REG_READ_INDEX    = 8'h18;
    localparam [7:0] REG_VALID_COUNT   = 8'h1C;
    localparam [7:0] REG_FRAME_COUNT   = 8'h20;
    localparam [7:0] REG_OVERWRITE_COUNT = 8'h24;
    localparam [7:0] REG_ERROR_COUNT   = 8'h28;
    localparam [7:0] REG_LAST_FRAME_BYTES = 8'h2C;
    localparam [7:0] REG_LAST_FRAME_SLOT = 8'h30;
    localparam [7:0] REG_FIFO_COUNT    = 8'h34;
    localparam [7:0] REG_BOUNDARY_MODE = 8'h38;
    // M4 debug: per-event diagnostic counters (RO) — added to find what
    // ERROR_COUNT was counting; not part of the public ring API.
    localparam [7:0] REG_DBG_BUSY     = 8'h3C;   // busy_protocol_event
    localparam [7:0] REG_DBG_IDLE     = 8'h40;   // idle_protocol_event
    localparam [7:0] REG_DBG_STARTB   = 8'h44;   // start_blocked_event
    localparam [7:0] REG_DBG_UNEXP    = 8'h48;   // unexpected_eof_event
    localparam [7:0] REG_DBG_OVF      = 8'h4C;   // overflow_event
    localparam [7:0] REG_DBG_SLOT     = 8'h50;   // slot_error_event
    localparam [7:0] REG_DBG_AXIR     = 8'h54;   // axi_response_error
    localparam [7:0] REG_DBG_SOF      = 8'h58;   // start_event (frames started)
    localparam [7:0] REG_DBG_PEAK     = 8'h5C;   // max fifo_count seen since reset

    localparam [1:0] RESP_OKAY   = 2'b00;
    localparam [1:0] RESP_SLVERR = 2'b10;
    localparam [1:0] AXI_IDLE = 2'd0;
    localparam [1:0] AXI_AW   = 2'd1;
    localparam [1:0] AXI_W    = 2'd2;
    localparam [1:0] AXI_B    = 2'd3;
    localparam integer MAX_BURST_BEATS = 128;
    // Effective burst cap: never more than half the FIFO, so a burst always
    // leaves headroom for the input stream while it drains.
    localparam integer BURST_MAX = (FIFO_DEPTH >= 2*MAX_BURST_BEATS) ?
                                   MAX_BURST_BEATS : (FIFO_DEPTH/2);

    // ---------------- CSR configuration registers ----------------
    reg        enable;
    reg [31:0] base_lo;
    reg [5:0]  base_hi;
    reg [31:0] slot_size;
    wire [37:0] base_addr = {base_hi, base_lo};

    // ---------------- Ring and frame state ----------------
    reg        frame_active;
    reg        frame_eof;
    reg        frame_invalid;
    reg        frame_valid_d;
    reg [2:0]  current_slot;
    reg [37:0] active_base;
    reg [37:0] active_slot_base;
    reg [31:0] active_slot_size;
    reg [2:0]  write_ptr;
    reg [2:0]  read_ptr;
    reg [3:0]  valid_count;
    reg [31:0] frame_count;
    reg [31:0] overwrite_count;
    reg [31:0] error_count;
    reg [31:0] dbg_busy_cnt, dbg_idle_cnt, dbg_startb_cnt, dbg_unexp_cnt;
    reg [31:0] dbg_ovf_cnt, dbg_slot_cnt, dbg_axir_cnt, dbg_sof_cnt;
    reg [31:0] dbg_fifo_peak;
    reg [31:0] last_frame_bytes;
    reg [2:0]  last_frame_slot;
    reg        overflow;
    reg        frame_error;
    reg        protocol_error;
    reg        axi_error;
    reg        slot_error;
    reg        config_error;

    // ---------------- Input FIFO ----------------
    localparam integer PTR_W = (FIFO_DEPTH <= 1) ? 1 : $clog2(FIFO_DEPTH);
    localparam integer COUNT_W = $clog2(FIFO_DEPTH + 1);
    reg [63:0] fifo_data [0:FIFO_DEPTH-1];
    reg [7:0]  fifo_keep [0:FIFO_DEPTH-1];
    reg [PTR_W-1:0] fifo_wr_ptr;
    reg [PTR_W-1:0] fifo_rd_ptr;
    reg [COUNT_W-1:0] fifo_count;
    wire fifo_empty = (fifo_count == 0);
    wire fifo_full = (fifo_count == FIFO_DEPTH);

    // ---------------- AXI master state ----------------
    reg [1:0]  axi_state;
    reg [7:0]  burst_len;       // 1..BURST_MAX beats
    reg [7:0]  w_index;
    reg [37:0] burst_addr;
    reg        burst_eof;
    reg [37:0] current_write_addr;
    reg [31:0] frame_bytes;

    wire [37:0] slot_end = active_slot_base + {6'd0, active_slot_size};
    wire [37:0] start_addr = base_addr +
                             ({35'd0, write_ptr} * {6'd0, slot_size});
    wire config_ok = (slot_size != 0) && (slot_size[2:0] == 0) &&
                     (base_addr[2:0] == 0);

    wire boundary_sof = (BOUNDARY_MODE == 0) ? frame_start_i :
                        (BOUNDARY_MODE == 1) ? (TVALID_I && TUSER_I[0]) :
                        TUSER_I[0];
    wire boundary_eof_raw = (BOUNDARY_MODE == 0) ? frame_end_i :
                            (BOUNDARY_MODE == 1) ? (TVALID_I && TLAST_I) :
                            (frame_valid_d && !TUSER_I[3]);

    // A new frame can only be allocated while the previous frame is completely
    // drained.  This deliberately favors deterministic ring accounting over
    // accepting an overlapping second frame.
    wire start_event = enable && boundary_sof && !frame_active &&
                       !frame_invalid && config_ok && fifo_empty &&
                       (axi_state == AXI_IDLE);
    wire start_blocked_event = enable && boundary_sof && !frame_active &&
                               !start_event && config_ok;
    wire config_error_event = enable && boundary_sof && !frame_active &&
                              !start_event && !config_ok;
    wire busy_protocol_event = frame_active &&
                               (boundary_sof || (frame_eof && TVALID_I));
    wire idle_protocol_event = enable && TVALID_I && !frame_active &&
                               !start_event;
    wire unexpected_eof_event = enable && boundary_eof_raw &&
                                !frame_active && !start_event;
    wire eof_event = enable && (frame_active || start_event) &&
                     boundary_eof_raw && !busy_protocol_event;

    wire fifo_pop = (axi_state == AXI_W) && M_WREADY;
    wire axi_b_handshake = (axi_state == AXI_B) && M_BVALID;
    wire axi_response_error = axi_b_handshake && (M_BRESP != RESP_OKAY);

    wire push_req = TVALID_I && (frame_active || start_event) &&
                    !frame_eof && !frame_invalid && !busy_protocol_event &&
                    !axi_response_error;
    wire fifo_push = push_req && (!fifo_full || fifo_pop);
    wire overflow_event = push_req && fifo_full && !fifo_pop;

    wire [7:0] available_burst = (fifo_count >= BURST_MAX) ?
                                 BURST_MAX : fifo_count;
    wire [37:0] burst_span = {30'd0, available_burst} << 3;
    wire burst_issue_ready = frame_active && !frame_invalid &&
                             (fifo_count != 0) &&
                             ((fifo_count >= BURST_MAX) || frame_eof) &&
                             !overflow_event && !busy_protocol_event &&
                             !axi_response_error;
    wire slot_error_event = (axi_state == AXI_IDLE) && burst_issue_ready &&
                            ((current_write_addr + burst_span) > slot_end);
    wire frame_error_event = overflow_event || busy_protocol_event ||
                             slot_error_event || axi_response_error;

    wire axi_commit_pulse = axi_b_handshake && burst_eof &&
                            !axi_response_error && !frame_invalid &&
                            !overflow_event && !busy_protocol_event &&
                            !slot_error_event;
    wire axi_discard_pulse = axi_b_handshake &&
                             (axi_response_error || frame_invalid ||
                              overflow_event || busy_protocol_event ||
                              slot_error_event);
    wire axi_empty_commit = (axi_state == AXI_IDLE) && frame_active &&
                            frame_eof && fifo_empty && !frame_invalid &&
                            !frame_error_event;
    wire frame_commit_event = axi_commit_pulse || axi_empty_commit;
    wire immediate_discard = slot_error_event ||
                             ((overflow_event || busy_protocol_event) &&
                              (axi_state == AXI_IDLE)) ||
                             (frame_invalid && (axi_state == AXI_IDLE));
    wire fifo_flush = start_event || axi_discard_pulse || immediate_discard;
    wire error_event = overflow_event || busy_protocol_event ||
                       idle_protocol_event || start_blocked_event ||
                       unexpected_eof_event || config_error_event ||
                       slot_error_event || axi_response_error;

    // M4 debug: one 32-bit counter per error_event term + frame starts.
    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            dbg_busy_cnt   <= 32'd0;
            dbg_idle_cnt   <= 32'd0;
            dbg_startb_cnt <= 32'd0;
            dbg_unexp_cnt  <= 32'd0;
            dbg_ovf_cnt    <= 32'd0;
            dbg_slot_cnt   <= 32'd0;
            dbg_axir_cnt   <= 32'd0;
            dbg_sof_cnt    <= 32'd0;
            dbg_fifo_peak  <= 32'd0;
        end else begin
            if (busy_protocol_event)  dbg_busy_cnt   <= dbg_busy_cnt   + 1'b1;
            if (idle_protocol_event)  dbg_idle_cnt   <= dbg_idle_cnt   + 1'b1;
            if (start_blocked_event)  dbg_startb_cnt <= dbg_startb_cnt + 1'b1;
            if (unexpected_eof_event) dbg_unexp_cnt  <= dbg_unexp_cnt  + 1'b1;
            if (overflow_event)       dbg_ovf_cnt    <= dbg_ovf_cnt    + 1'b1;
            if (slot_error_event)     dbg_slot_cnt   <= dbg_slot_cnt   + 1'b1;
            if (axi_response_error)   dbg_axir_cnt   <= dbg_axir_cnt   + 1'b1;
            if (start_event)          dbg_sof_cnt    <= dbg_sof_cnt    + 1'b1;
            if ({24'd0, fifo_count} > dbg_fifo_peak) dbg_fifo_peak <= {24'd0, fifo_count};
        end
    end

    function [2:0] next_slot(input [2:0] p);
        begin
            next_slot = (p == 3'd7) ? 3'd0 : p + 1'b1;
        end
    endfunction

    function [3:0] keep_count(input [7:0] k);
        integer n;
        begin
            keep_count = 4'd0;
            for (n = 0; n < 8; n = n + 1)
                keep_count = keep_count + k[n];
        end
    endfunction

    function is_mapped(input [7:0] offset);
        begin
            case (offset)
                REG_CONTROL, REG_BASE_LO, REG_BASE_HI, REG_SLOT_SIZE,
                REG_STATUS, REG_WRITE_INDEX, REG_READ_INDEX, REG_VALID_COUNT,
                REG_FRAME_COUNT, REG_OVERWRITE_COUNT, REG_ERROR_COUNT,
                REG_LAST_FRAME_BYTES, REG_LAST_FRAME_SLOT, REG_FIFO_COUNT,
                REG_BOUNDARY_MODE,
                REG_DBG_BUSY, REG_DBG_IDLE, REG_DBG_STARTB, REG_DBG_UNEXP,
                REG_DBG_OVF, REG_DBG_SLOT, REG_DBG_AXIR, REG_DBG_SOF,
                REG_DBG_PEAK:
                                       is_mapped = 1'b1;
                default: is_mapped = 1'b0;
            endcase
        end
    endfunction

    // ---------------- AXI master output assignments ----------------
    assign M_AWID    = 8'd0;
    assign M_AWADDR  = burst_addr;
    assign M_AWLEN   = burst_len - 8'd1;
    assign M_AWSIZE  = 3'd3;       // 8 bytes per beat
    assign M_AWBURST = 2'b01;      // INCR
    assign M_AWLOCK  = 1'b0;
    assign M_AWCACHE = 4'd0;
    assign M_AWPROT  = 3'd0;
    assign M_AWQOS   = 4'd0;
    assign M_AWREGION = 4'd0;
    assign M_AWVALID = (axi_state == AXI_AW);
    assign M_AWUSER  = 1'b0;
    assign M_WDATA   = fifo_data[fifo_rd_ptr];
    assign M_WSTRB   = fifo_keep[fifo_rd_ptr];
    assign M_WLAST   = (w_index == (burst_len - 1'b1));
    assign M_WVALID  = (axi_state == AXI_W);
    assign M_WUSER   = 1'b0;
    assign M_BREADY  = (axi_state == AXI_B);
    assign M_BUSER   = 1'b0;

    assign M_ARID     = 8'd0;
    assign M_ARADDR   = 38'd0;
    assign M_ARLEN    = 8'd0;
    assign M_ARSIZE   = 3'd0;
    assign M_ARBURST  = 2'b00;
    assign M_ARLOCK   = 1'b0;
    assign M_ARCACHE  = 4'd0;
    assign M_ARPROT   = 3'd0;
    assign M_ARQOS    = 4'd0;
    assign M_ARREGION = 4'd0;
    assign M_ARVALID  = 1'b0;
    assign M_ARUSER   = 1'b0;
    assign M_RREADY   = 1'b0;
    assign M_RUSER    = 1'b0;

    // ---------------- FIFO write/read pointers ----------------
    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            fifo_wr_ptr <= {PTR_W{1'b0}};
            fifo_rd_ptr <= {PTR_W{1'b0}};
            fifo_count  <= {COUNT_W{1'b0}};
        end else if (fifo_flush) begin
            fifo_wr_ptr <= {PTR_W{1'b0}};
            fifo_rd_ptr <= {PTR_W{1'b0}};
            fifo_count  <= {COUNT_W{1'b0}};
            if (start_event && fifo_push) begin
                fifo_data[0] <= TDATA_I;
                fifo_keep[0] <= TKEEP_I;
                if (FIFO_DEPTH == 1)
                    fifo_wr_ptr <= {PTR_W{1'b0}};
                else
                    fifo_wr_ptr <= {{(PTR_W-1){1'b0}}, 1'b1};
                fifo_count <= {{(COUNT_W-1){1'b0}}, 1'b1};
            end
        end else begin
            if (fifo_push) begin
                fifo_data[fifo_wr_ptr] <= TDATA_I;
                fifo_keep[fifo_wr_ptr] <= TKEEP_I;
                if (fifo_wr_ptr == FIFO_DEPTH-1)
                    fifo_wr_ptr <= {PTR_W{1'b0}};
                else
                    fifo_wr_ptr <= fifo_wr_ptr + 1'b1;
            end
            if (fifo_pop) begin
                if (fifo_rd_ptr == FIFO_DEPTH-1)
                    fifo_rd_ptr <= {PTR_W{1'b0}};
                else
                    fifo_rd_ptr <= fifo_rd_ptr + 1'b1;
            end
            case ({fifo_push, fifo_pop})
                2'b10: fifo_count <= fifo_count + 1'b1;
                2'b01: fifo_count <= fifo_count - 1'b1;
                default: fifo_count <= fifo_count;
            endcase
        end
    end

    // ---------------- Ring/frame control ----------------
    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            frame_active      <= 1'b0;
            frame_eof         <= 1'b0;
            frame_invalid     <= 1'b0;
            frame_valid_d     <= 1'b0;
            current_slot      <= 3'd0;
            active_base       <= 38'd0;
            active_slot_base  <= 38'd0;
            active_slot_size  <= 32'd0;
            write_ptr         <= 3'd0;
            read_ptr          <= 3'd0;
            valid_count       <= 4'd0;
            frame_count       <= 32'd0;
            overwrite_count   <= 32'd0;
            error_count       <= 32'd0;
            last_frame_bytes  <= 32'd0;
            last_frame_slot   <= 3'd0;
            overflow          <= 1'b0;
            frame_error       <= 1'b0;
            protocol_error    <= 1'b0;
            axi_error         <= 1'b0;
            slot_error        <= 1'b0;
            config_error      <= 1'b0;
        end else begin
            frame_valid_d <= TUSER_I[3];
            if (error_event)
                error_count <= error_count + 1'b1;
            if (overflow_event)
                overflow <= 1'b1;
            if (busy_protocol_event || idle_protocol_event ||
                start_blocked_event || unexpected_eof_event)
                protocol_error <= 1'b1;
            if (config_error_event)
                config_error <= 1'b1;
            if (slot_error_event)
                slot_error <= 1'b1;
            if (axi_response_error)
                axi_error <= 1'b1;
            if (frame_error_event)
                frame_error <= 1'b1;

            if (start_event) begin
                frame_active     <= 1'b1;
                frame_eof        <= eof_event;
                frame_invalid    <= 1'b0;
                current_slot     <= write_ptr;
                active_base      <= base_addr;
                active_slot_base <= start_addr;
                active_slot_size <= slot_size;
                if (valid_count == 4'd8) begin
                    read_ptr        <= next_slot(read_ptr);
                    valid_count     <= valid_count - 1'b1;
                    overwrite_count <= overwrite_count + 1'b1;
                end
            end else if (frame_commit_event) begin
                // commit_pulse and empty_commit both imply a valid, drained frame.
                valid_count      <= valid_count + 1'b1;
                write_ptr        <= next_slot(write_ptr);
                frame_count      <= frame_count + 1'b1;
                last_frame_bytes <= frame_bytes;
                last_frame_slot  <= current_slot;
                frame_active     <= 1'b0;
                frame_eof        <= 1'b0;
                frame_invalid    <= 1'b0;
            end else if (axi_discard_pulse || immediate_discard) begin
                frame_active  <= 1'b0;
                frame_eof     <= 1'b0;
                frame_invalid <= 1'b0;
            end else if (frame_active) begin
                if (eof_event)
                    frame_eof <= 1'b1;
                if (overflow_event || busy_protocol_event || slot_error_event) begin
                    frame_invalid <= 1'b1;
                    frame_eof     <= 1'b1;
                end
            end
        end
    end

    // ---------------- AXI burst engine ----------------
    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            axi_state          <= AXI_IDLE;
            burst_len          <= 8'd0;
            w_index            <= 8'd0;
            burst_addr         <= 38'd0;
            burst_eof          <= 1'b0;
            current_write_addr <= 38'd0;
            frame_bytes        <= 32'd0;
        end else if (start_event) begin
            axi_state          <= AXI_IDLE;
            burst_len          <= 8'd0;
            w_index            <= 8'd0;
            burst_eof          <= 1'b0;
            current_write_addr <= start_addr;
            frame_bytes        <= 32'd0;
        end else if (axi_discard_pulse || axi_commit_pulse || immediate_discard) begin
            axi_state <= AXI_IDLE;
            burst_len <= 8'd0;
            w_index   <= 8'd0;
            burst_eof <= 1'b0;
        end else begin
            case (axi_state)
                AXI_IDLE: begin
                    if (burst_issue_ready && !slot_error_event) begin
                        burst_len  <= available_burst;
                        burst_addr <= current_write_addr;
                        burst_eof  <= frame_eof && (fifo_count <= BURST_MAX);
                        axi_state  <= AXI_AW;
                    end
                end
                AXI_AW: begin
                    if (M_AWREADY) begin
                        axi_state <= AXI_W;
                        w_index   <= 8'd0;
                    end
                end
                AXI_W: begin
                    if (M_WREADY) begin
                        current_write_addr <= current_write_addr + 38'd8;
                        frame_bytes <= frame_bytes + keep_count(fifo_keep[fifo_rd_ptr]);
                        if (w_index == (burst_len - 1'b1)) begin
                            axi_state <= AXI_B;
                            w_index   <= 8'd0;
                        end else begin
                            w_index <= w_index + 1'b1;
                        end
                    end
                end
                AXI_B: begin
                    if (M_BVALID)
                        axi_state <= AXI_IDLE;
                end
                default: axi_state <= AXI_IDLE;
            endcase
        end
    end

    // ---------------- CSR read data mux ----------------
    wire [31:0] status_word = {21'd0, config_error, frame_error, slot_error,
                               axi_error, protocol_error, frame_invalid, overflow,
                               fifo_full, fifo_empty, frame_eof, frame_active};

    function [31:0] read_reg(input [7:0] offset);
        begin
            case (offset)
                REG_CONTROL:         read_reg = {31'd0, enable};
                REG_BASE_LO:         read_reg = base_lo;
                REG_BASE_HI:         read_reg = {26'd0, base_hi};
                REG_SLOT_SIZE:       read_reg = slot_size;
                REG_STATUS:          read_reg = status_word;
                REG_WRITE_INDEX:     read_reg = {29'd0, write_ptr};
                REG_READ_INDEX:      read_reg = {29'd0, read_ptr};
                REG_VALID_COUNT:     read_reg = {28'd0, valid_count};
                REG_FRAME_COUNT:     read_reg = frame_count;
                REG_OVERWRITE_COUNT: read_reg = overwrite_count;
                REG_ERROR_COUNT:     read_reg = error_count;
                REG_LAST_FRAME_BYTES: read_reg = last_frame_bytes;
                REG_LAST_FRAME_SLOT: read_reg = {29'd0, last_frame_slot};
                REG_FIFO_COUNT:      read_reg = fifo_count;
                REG_BOUNDARY_MODE:   read_reg = BOUNDARY_MODE;
                REG_DBG_BUSY:        read_reg = dbg_busy_cnt;
                REG_DBG_IDLE:        read_reg = dbg_idle_cnt;
                REG_DBG_STARTB:      read_reg = dbg_startb_cnt;
                REG_DBG_UNEXP:       read_reg = dbg_unexp_cnt;
                REG_DBG_OVF:         read_reg = dbg_ovf_cnt;
                REG_DBG_SLOT:        read_reg = dbg_slot_cnt;
                REG_DBG_AXIR:        read_reg = dbg_axir_cnt;
                REG_DBG_SOF:         read_reg = dbg_sof_cnt;
                REG_DBG_PEAK:        read_reg = dbg_fifo_peak;
                default:             read_reg = 32'd0;
            endcase
        end
    endfunction

    // ---------------- CSR read channel ----------------
    reg        rd_busy;
    reg        r_valid;
    reg        r_last;
    reg [31:0] r_data;
    reg [1:0]  r_resp;
    reg [31:0] r_addr;
    reg [8:0]  r_cnt;
    reg        r_issingle;
    reg [7:0]  arid_r;
    reg [0:0]  aruser_r;

    assign ARREADY = !rd_busy;
    assign RVALID  = r_valid;
    assign RDATA   = r_data;
    assign RRESP   = r_resp;
    assign RLAST   = r_last;
    assign RID     = arid_r;
    assign RUSER   = aruser_r;
    wire ar_accept = ARVALID && ARREADY;
    wire r_handshake = r_valid && RREADY;

    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            rd_busy   <= 1'b0;
            r_valid   <= 1'b0;
            r_last    <= 1'b0;
            r_data    <= 32'd0;
            r_resp    <= RESP_OKAY;
            r_addr    <= 32'd0;
            r_cnt     <= 9'd0;
            r_issingle <= 1'b1;
            arid_r    <= 8'd0;
            aruser_r  <= 1'b0;
        end else begin
            if (r_handshake)
                r_valid <= 1'b0;
            if (ar_accept) begin
                r_addr     <= ARADDR;
                r_cnt      <= {1'b0, ARLEN} + 1'b1;
                arid_r     <= ARID;
                aruser_r   <= ARUSER;
                r_issingle <= (ARLEN == 0);
                rd_busy    <= 1'b1;
            end
            if (rd_busy && !r_valid) begin
                r_valid <= 1'b1;
                r_data  <= read_reg(r_addr[7:0]);
                r_resp  <= (!is_mapped(r_addr[7:0]) && r_issingle) ?
                           RESP_SLVERR : RESP_OKAY;
                r_last  <= (r_cnt == 1);
                if (r_cnt == 1) begin
                    r_cnt <= 9'd0;
                end else begin
                    r_cnt  <= r_cnt - 1'b1;
                    r_addr <= r_addr + 32'd4;
                end
            end
            if (r_handshake && r_last)
                rd_busy <= 1'b0;
        end
    end

    // ---------------- CSR write channel ----------------
    reg        wr_busy;
    reg [31:0] w_addr;
    reg [8:0]  w_cnt;
    reg [7:0]  wid_r;
    reg        w_resp_error;
    reg        b_valid;
    reg [1:0]  b_resp;
    reg [7:0]  bid_r;

    assign AWREADY = !wr_busy && !b_valid;
    assign WREADY  = wr_busy;
    assign BVALID  = b_valid;
    assign BRESP   = b_resp;
    assign BID     = bid_r;
    assign BUSER   = 1'b0;
    wire aw_accept = AWVALID && AWREADY;
    wire w_accept  = WVALID && WREADY;
    wire b_handshake = b_valid && BREADY;

    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            enable      <= 1'b0;
            base_lo     <= 32'd0;
            base_hi     <= 6'd0;
            slot_size   <= 32'h00800000;
            wr_busy     <= 1'b0;
            w_addr      <= 32'd0;
            w_cnt       <= 9'd0;
            wid_r       <= 8'd0;
            w_resp_error <= 1'b0;
            b_valid     <= 1'b0;
            b_resp      <= RESP_OKAY;
            bid_r       <= 8'd0;
        end else begin
            if (b_handshake)
                b_valid <= 1'b0;
            if (aw_accept) begin
                w_addr       <= AWADDR;
                w_cnt        <= {1'b0, AWLEN} + 1'b1;
                wid_r        <= AWID;
                w_resp_error <= !is_mapped(AWADDR[7:0]);
                wr_busy      <= 1'b1;
            end
            if (w_accept) begin
                if (is_mapped(w_addr[7:0])) begin
                    case (w_addr[7:0])
                        REG_CONTROL: begin
                            if (WSTRB[0]) enable <= WDATA[0];
                        end
                        REG_BASE_LO: begin
                            if (WSTRB[0]) base_lo[7:0]   <= WDATA[7:0];
                            if (WSTRB[1]) base_lo[15:8]  <= WDATA[15:8];
                            if (WSTRB[2]) base_lo[23:16] <= WDATA[23:16];
                            if (WSTRB[3]) base_lo[31:24] <= WDATA[31:24];
                        end
                        REG_BASE_HI: begin
                            if (WSTRB[0]) base_hi <= WDATA[5:0];
                        end
                        REG_SLOT_SIZE: begin
                            if (WSTRB[0]) slot_size[7:0]   <= WDATA[7:0];
                            if (WSTRB[1]) slot_size[15:8]  <= WDATA[15:8];
                            if (WSTRB[2]) slot_size[23:16] <= WDATA[23:16];
                            if (WSTRB[3]) slot_size[31:24] <= WDATA[31:24];
                        end
                        default: begin
                            // Hardware-owned status registers ignore writes.
                        end
                    endcase
                end else begin
                    w_resp_error <= 1'b1;
                end
                if (WLAST || (w_cnt == 1)) begin
                    wr_busy <= 1'b0;
                    b_valid <= 1'b1;
                    bid_r   <= wid_r;
                    b_resp  <= (w_resp_error || !is_mapped(w_addr[7:0])) ?
                               RESP_SLVERR : RESP_OKAY;
                    w_cnt   <= 9'd0;
                end else begin
                    w_addr <= w_addr + 32'd4;
                    w_cnt  <= w_cnt - 1'b1;
                end
            end
        end
    end

endmodule

`default_nettype wire
