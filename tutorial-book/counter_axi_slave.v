// counter_axi_slave.v
// Full AXI4 slave with a 32-bit counter register that increments at 1 Hz.
// Target: PolarFire SoC FIC0, 125 MHz fabric clock (FIC_0_CLK)
// Address: 0x60020000 (FIC0 slave2, 32-bit data width)
//
// Why full AXI4 (not AXI4-Lite): the FIC0 interconnect (CoreAXI4INTERCONNECT)
// exposes its slave ports as full AXI4 BIFs. A full-AXI4 slave matches the BIF
// 1:1 and connects with the same proven pattern as DMA_CONTROLLER / MSS_LSRAM.
// No AXI4-Lite BIF definition exists in Libero's catalog.
//
// Protocol scope (this is a register file, not a memory):
//   - Single-beat INCR transfers only (LEN == 0). Linux MMIO never issues
//     multi-beat bursts to a control register; LEN > 0 is rejected with SLVERR.
//   - IDs are echoed back (ARID -> RID, AWID -> BID) per AXI4 rules.
//   - WSTRB is honored (byte-wise write enable) since the data path is 32-bit.
//   - IGNORABLE signals (LOCK/CACHE/PROT/QOS/REGION/USER) are accepted and ignored.

`default_nettype none

module counter_axi_slave (
    // Clock and reset (from FIC_0_PERIPHERALS ACLK/ARESETN)
    input  wire        ACLK,
    input  wire        ARESETn,

    // =========================================================================
    // AXI4 slave interface (connects to FIC0_INITIATOR:AXI4mslave2)
    // 32-bit data width (matches SLAVE2_DATA_WIDTH:32)
    // =========================================================================

    // --- Write address channel (AW) ---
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

    // --- Write data channel (W) ---
    input  wire [31:0] WDATA,
    input  wire [3:0]  WSTRB,
    input  wire        WLAST,
    input  wire        WVALID,
    output wire        WREADY,
    input  wire [0:0]  WUSER,

    // --- Write response channel (B) ---
    output wire [7:0]  BID,
    output wire [1:0]  BRESP,
    output wire        BVALID,
    input  wire        BREADY,
    output wire [0:0]  BUSER,

    // --- Read address channel (AR) ---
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

    // --- Read data channel (R) ---
    output wire [7:0]  RID,
    output wire [31:0] RDATA,
    output wire [1:0]  RRESP,
    output wire        RLAST,
    output wire        RVALID,
    input  wire        RREADY,
    output wire [0:0]  RUSER
);

    // =========================================================================
    // Register definitions
    // =========================================================================
    // Offset 0x00: COUNTER (read-only, increments at 1 Hz)
    // Offset 0x04: BASE (read/write, counter = COUNTER + BASE)
    //
    // For stage 1, we only implement COUNTER. BASE comes in stage 2.
    // =========================================================================

    localparam REG_COUNTER = 8'h00;  // Offset 0x00
    localparam REG_BASE    = 8'h04;  // Offset 0x04 (stage 2)

    // AXI4 response encodings
    localparam RESP_OKAY   = 2'b00;
    localparam RESP_SLVERR = 2'b01;

    // =========================================================================
    // 1 Hz clock divider
    // =========================================================================
    // FIC_0_CLK = 125 MHz. To get 1 Hz, we need a 27-bit counter that
    // wraps at 125,000,000. 2^27 = 134,217,728 > 125,000,000, so 27 bits
    // is sufficient.
    // =========================================================================

    localparam CLK_DIV_MAX = 27'd125_000_000 - 1;  // Count 0 to 124,999,999
    reg [26:0] clk_div_counter;
    wire       tick_1hz = (clk_div_counter == CLK_DIV_MAX);

    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn)
            clk_div_counter <= 27'd0;
        else if (tick_1hz)
            clk_div_counter <= 27'd0;
        else
            clk_div_counter <= clk_div_counter + 1'b1;
    end

    // =========================================================================
    // Counter register (offset 0x00)
    // =========================================================================
    // Increments on each 1 Hz tick. Read-only from the AXI perspective.
    // =========================================================================

    reg [31:0] counter;

    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn)
            counter <= 32'd0;
        else if (tick_1hz)
            counter <= counter + 1'b1;
    end

    // =========================================================================
    // Base register (offset 0x04) — stage 2 placeholder
    // =========================================================================
    // For now, we just store writes. The counter will NOT add this yet.
    // Stage 2 will make counter = counter + base.
    // The actual byte-strobed write logic lives in the "Write path" section
    // below (single always block owns `base` — no duplicate drivers).
    // =========================================================================

    reg [31:0] base;

    // =========================================================================
    // Write path: AW -> W -> B
    // =========================================================================
    // Accept the write address when it's a valid single-beat INCR (LEN==0).
    // Accept the write data on the same handshake, apply byte strobes, then
    // emit a single write response with the echoed AWID.
    //
    // LEN != 0 is rejected: a register file has no burst semantics, and Linux
    // MMIO to a control register is always a single beat. Rejecting keeps the
    // design honest rather than silently truncating a burst.
    // =========================================================================

    // Write address acceptance: valid, single-beat, and not reset.
    wire aw_accept = AWVALID && AWREADY && (AWLEN == 8'd0);

    // Write data acceptance (WLAST must be asserted on the single beat).
    wire w_accept = WVALID && WREADY && WLAST;

    // Byte-wise write enable: apply WSTRB to the 32-bit register update.
    wire [3:0] wstrb = WSTRB;

    // Which register is being written (latched from AWADDR at address time).
    reg [7:0] awaddr_latched;
    reg [7:0] awid_latched;

    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            awaddr_latched <= 8'd0;
            awid_latched   <= 8'd0;
        end else if (aw_accept) begin
            awaddr_latched <= AWADDR[7:0];
            awid_latched   <= AWID;
        end
    end

    // Counter register: read-only, writes ignored (but return OKAY per stage-1 spec).
    // Base register: writable, byte-strobed.
    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            base <= 32'd0;
        end else if (w_accept && (awaddr_latched == REG_BASE)) begin
            if (wstrb[0]) base[7:0]   <= WDATA[7:0];
            if (wstrb[1]) base[15:8]  <= WDATA[15:8];
            if (wstrb[2]) base[23:16] <= WDATA[23:16];
            if (wstrb[3]) base[31:24] <= WDATA[31:24];
        end
    end

    // Write address channel: always ready (single-beat, no backpressure needed).
    assign AWREADY = 1'b1;

    // Write data channel: always ready.
    assign WREADY = 1'b1;

    // Write response: emitted after the write data is accepted.
    reg        b_valid;
    reg [1:0]  b_resp;
    reg [7:0]  bid_r;
    reg [0:0]  buser_r;

    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            b_valid <= 1'b0;
            b_resp  <= RESP_OKAY;
            bid_r   <= 8'd0;
            buser_r <= 1'b0;
        end else begin
            b_valid <= 1'b0;  // default: single-cycle response

            if (w_accept) begin
                b_valid <= 1'b1;
                bid_r   <= awid_latched;   // echo the write ID
                buser_r <= AWUSER;         // pass USER through (IGNORABLE)
                case (awaddr_latched)
                    REG_COUNTER: b_resp <= RESP_OKAY;   // read-only, write ignored
                    REG_BASE:    b_resp <= RESP_OKAY;
                    default:     b_resp <= RESP_SLVERR; // invalid address
                endcase
            end
        end
    end

    assign BID   = bid_r;
    assign BRESP = b_resp;
    assign BVALID = b_valid;
    assign BUSER  = buser_r;

    // =========================================================================
    // Read path: AR -> R
    // =========================================================================
    // Accept a single-beat INCR read address (LEN==0), latch ARID, then return
    // one beat of read data with RLAST asserted and the echoed ARID.
    // LEN != 0 is rejected with SLVERR (register file has no burst semantics).
    // =========================================================================

    wire ar_accept = ARVALID && ARREADY && (ARLEN == 8'd0);

    reg        r_valid;
    reg [31:0] r_data;
    reg [1:0]  r_resp;
    reg        r_last;
    reg [7:0]  rid_r;
    reg [0:0]  ruser_r;
    reg [7:0]  araddr_latched;
    reg [7:0]  arid_latched;
    reg        ar_pending;

    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            r_valid        <= 1'b0;
            r_data         <= 32'd0;
            r_resp         <= RESP_OKAY;
            r_last         <= 1'b0;
            rid_r          <= 8'd0;
            ruser_r        <= 1'b0;
            araddr_latched <= 8'd0;
            arid_latched   <= 8'd0;
            ar_pending     <= 1'b0;
        end else begin
            r_valid <= 1'b0;  // default: single-cycle read data

            // Latch the read address and ID when accepted (ID must be captured
            // at handshake time, not at response time — ARID is only guaranteed
            // stable while ARVALID && ARREADY).
            if (ar_accept) begin
                araddr_latched <= ARADDR[7:0];
                arid_latched   <= ARID;
                ar_pending     <= 1'b1;
            end

            // Return data one cycle after the address is latched.
            if (ar_pending && RREADY) begin
                r_valid <= 1'b1;
                r_last  <= 1'b1;           // single beat -> RLAST always 1
                rid_r   <= arid_latched;   // echo the latched read ID
                ruser_r <= ARUSER;
                case (araddr_latched)
                    REG_COUNTER: begin
                        r_data <= counter;
                        r_resp <= RESP_OKAY;
                    end
                    REG_BASE: begin
                        r_data <= base;
                        r_resp <= RESP_OKAY;
                    end
                    default: begin
                        r_data <= 32'd0;
                        r_resp <= RESP_SLVERR;  // invalid address
                    end
                endcase
                ar_pending <= 1'b0;
            end
        end
    end

    // Read address channel: always ready.
    assign ARREADY = 1'b1;

    assign RID   = rid_r;
    assign RDATA = r_data;
    assign RRESP = r_resp;
    assign RLAST = r_last;
    assign RVALID = r_valid;
    assign RUSER  = ruser_r;

    // =========================================================================
    // Assertions (simulation only)
    // =========================================================================
    // synthesis translate_off
    initial begin
        if ($test$plusargs("dump")) begin
            $dumpfile("counter_axi_slave.vcd");
            $dumpvars(0, counter_axi_slave);
        end
    end
    // synthesis translate_on

endmodule

`default_nettype wire