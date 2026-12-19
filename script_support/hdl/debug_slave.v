// debug_slave.v - diagnostic "logic-analyzer" AXI4 slave.
// Purpose: a SEPARATE always-responding slave at 0x60030000 (interconnect slave3)
// that returns a fixed signature (0xCAFEBABE) for any read. Reading it:
//   - returns MAGIC  => our custom design IS loaded and the burst-read path works
//                       => the counter hang (slave2) is counter-specific.
//   - wedges/dead    => our design is NOT loaded (stock fabric) => boot/loading issue.
// Burst-capable (returns LEN+1 beats, RLAST on last) so it behaves like the DMA.

`default_nettype none

module debug_slave (
    input  wire        ACLK,
    input  wire        ARESETn,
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
    localparam [31:0] MAGIC = 32'hCAFE_BABE;

    // ---- read: always respond, return LEN+1 beats of MAGIC ----
    assign ARREADY = !rd_busy;   // do not consume a second address mid-burst
    reg        rd_busy;
    reg        r_valid;
    reg        r_last;
    reg [7:0]  r_cnt;
    reg [7:0]  arid_l;
    reg [31:0] r_data;
    wire ar_accept   = ARVALID && ARREADY;
    wire r_handshake = r_valid && RREADY;

    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            rd_busy <= 1'b0; r_valid <= 1'b0; r_last <= 1'b0;
            r_cnt <= 8'd0; arid_l <= 8'd0; r_data <= 32'd0;
        end else begin
            if (r_handshake) r_valid <= 1'b0;
            if (ar_accept) begin
                rd_busy <= 1'b1;
                r_cnt   <= ARLEN + 8'd1;
                arid_l  <= ARID;
            end
            if (rd_busy && !r_valid) begin
                r_valid <= 1'b1;
                r_last  <= (r_cnt == 8'd1);
                r_data  <= MAGIC;
                if (r_cnt == 8'd1) begin rd_busy <= 1'b0; r_cnt <= 8'd0; end
                else r_cnt <= r_cnt - 8'd1;
            end
        end
    end

    assign RID    = arid_l;
    assign RDATA  = r_data;
    assign RRESP  = 2'b00;
    assign RLAST  = r_last;
    assign RVALID = r_valid;
    assign RUSER  = 1'b0;

    // ---- write: accept and respond OKAY ----
    assign AWREADY = 1'b1;
    assign WREADY  = 1'b1;
    reg        b_valid;
    reg [7:0]  bid_l;
    reg [0:0]  buser_l;
    wire b_handshake = b_valid && BREADY;
    wire w_done      = WVALID && WREADY && WLAST;

    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            b_valid <= 1'b0; bid_l <= 8'd0; buser_l <= 1'b0;
        end else begin
            if (b_handshake) b_valid <= 1'b0;
            if (AWVALID && AWREADY) begin bid_l <= AWID; buser_l <= AWUSER; end
            if (w_done) b_valid <= 1'b1;
        end
    end

    assign BID    = bid_l;
    assign BRESP  = 2'b00;
    assign BVALID = b_valid;
    assign BUSER  = buser_l;

endmodule

`default_nettype wire
