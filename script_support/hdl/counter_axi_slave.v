// counter_axi_slave.v  — burst-capable AXI4 slave (register file) + heartbeat
//
// ROOT-CAUSE FIX: the MSS issues 64-bit AXI reads/writes. The CoreAXI4INTERCONNECT
// splits these into a 2-beat burst (ARLEN=1 / AWLEN=1) for this 32-bit slave.
// The previous RTL only accepted LEN==0, so a burst read/write HUNG the bus
// (asserted ARREADY but never produced RVALID/BVALID). The working DMA controller
// handles bursts — this now does too, so it behaves like the DMA/LSRAM.
//
// Registers: 0x00 COUNTER (RO, reads as BASE + free-running 1 Hz count), 0x04 BASE (RW),
//            0x08 IRQ_STATUS (RO; bit0 = pending, write-1-to-clear), 0x0C HEARTBEAT (RO, @ACLK)
//            0x10 MBX0 = CAM_STATUS (RO: bit0 sticky link; bits[6:1] = M1 diag:
//                   rxclk level, pll_lock, clk_train_err, clk_train_done, l1, l0;
//                   M2 pixel diag: bits[14:7] = DATA_TYPE_O, bits[30:15] = WORD_COUNT_O)
//            0x14 MBX1 = CAM_FRAMES (RO hardware status: FRAME_END count via toggle CDC)
//            0x18       MBX2 = RX_CLK_G edge counter (RO; diag)
//            0x1C-0x20 MBX3..MBX4 (RW scratch, general-purpose debug mailboxes)
//            Writes to MBX0/MBX1/MBX2 return OKAY but are ignored (hardware-owned).
//            Camera-status inputs cam_link_i / cam_frame_toggle_i come from
//            camera_status (pixel-clock domain); synced/edge-detected here.
//
// Protocol: accept any ARLEN/AWLEN, honour each beat's address, RLAST/BVALID on
// the final beat. Unmapped single-beat reads -> SLVERR; burst filler -> OKAY/0.

`default_nettype none

module counter_axi_slave (
    input  wire        ACLK,
    input  wire        ARESETn,

    output wire        IRQ,            // level interrupt -> MSS_INT_F2M[1] (PLIC 119)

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
    output wire [0:0]  RUSER,

    // Camera-status inputs (M1 observation; pixel-clock domain signals):
    input  wire        cam_link_i,          // sticky training-done (2FF'd upstream)
    input  wire        cam_frame_toggle_i,  // toggles once per decoder FRAME_END
    // M1 diagnostic inputs (FABCLK-domain observation of the RX chain):
    input  wire        rxclk_i,             // RX_CLK_G level (recovered clock lane)
    input  wire        pll_lock_i,          // PF_CCC_C1 pixel PLL lock
    input  wire        clk_train_err_i,     // IOD clock-lane training error
    input  wire        clk_train_done_i,    // IOD clock-lane training done
    input  wire        l1_train_done_i,     // lane-1 bit-alignment training done
    input  wire        l0_train_done_i,     // lane-0 bit-alignment training done
    // M2 pixel-validity taps (decoder packet-header outputs, pixel-clock domain;
    // quasi-static per frame -- 2FF-synced here; tearing on change is benign for diag):
    input  wire [7:0]  data_type_i,         // DATA_TYPE_O: MIPI data type (0x2B = RAW10)
    input  wire [15:0] word_count_i         // WORD_COUNT_O: bytes per line (3240 = OV5647 FULL)
);

    localparam [7:0] REG_COUNTER    = 8'h00;
    localparam [7:0] REG_BASE       = 8'h04;
    localparam [7:0] REG_IRQ_STATUS = 8'h08;   // IRQ pending (RO; write-1-to-clear)
    localparam [7:0] REG_HEARTBEAT  = 8'h0C;
    localparam [7:0] REG_MBX0       = 8'h10;   // general-purpose debug mailboxes (RW scratch)
    localparam [7:0] REG_MBX1       = 8'h14;
    localparam [7:0] REG_MBX2       = 8'h18;
    localparam [7:0] REG_MBX3       = 8'h1C;
    localparam [7:0] REG_MBX4       = 8'h20;
    localparam [1:0] RESP_OKAY   = 2'b00;
    localparam [1:0] RESP_SLVERR = 2'b10;   // AXI: SLVERR=10 (2'b01 is EXOKAY)

    // ---------------- 1 Hz divider (125 MHz) ----------------
    localparam [26:0] CLK_DIV_MAX = 27'd125_000_000 - 1;
    reg [26:0] clk_div;
    wire tick_1hz = (clk_div == CLK_DIV_MAX);
    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) clk_div <= 27'd0;
        else if (tick_1hz) clk_div <= 27'd0;
        else clk_div <= clk_div + 1'b1;
    end

    // ---------------- registers ----------------
    reg [31:0] counter;
    reg [31:0] heartbeat;
    reg [31:0] base;
    reg [31:0] mbx3, mbx4; // debug mailboxes (RW scratch; MBX0/1/2 are hardware-owned now)

    // ---------------- camera-status observation (hardware-driven MBX0/MBX1) ----
    // cam_link_i: quasi-static level from the pixel domain -> 2FF sync.
    // cam_frame_toggle_i: one toggle per FRAME_END -> 2FF sync + XOR edge detect.
    // Toggle CDC: each source toggle yields exactly one ACLK-wide count pulse
    // (frame toggles are ~50 Hz vs 125 MHz ACLK — no pulse can be missed).
    reg cam_link_meta, cam_link_sync;
    reg ft_meta, ft_sync;
    reg [31:0] frame_count;
    wire [5:0] cam_status = {l0_train_done_i, l1_train_done_i, clk_train_done_i,
                             clk_train_err_i, pll_lock_i, rxclk_i};
    // M1 diagnostics: cam_status = {l0_done, l1_done, clk_train_done,
    // clk_train_error, pll_lock, rxclk}. Bits 1..5 are quasi-static status
    // (2FF synced); bit 0 (rxclk = recovered MIPI clock, ~56 MHz) is also
    // 2FF synced, then edge-detected into rxclk_edges so
    // the FABCLK domain can prove the clock lane is alive (mbx2).
    reg [5:0]  stat_meta, stat_sync;
    reg        rxclk_d;
    reg [23:0] rxclk_edges;
    reg [7:0]  dtype_meta, dtype_sync;   // M2 pixel diag: DATA_TYPE_O 2FF sync
    reg [15:0] wc_meta, wc_sync;         // M2 pixel diag: WORD_COUNT_O 2FF sync
    wire       rxclk_edge = stat_sync[0] ^ rxclk_d;
    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            cam_link_meta <= 1'b0; cam_link_sync <= 1'b0;
            ft_meta <= 1'b0;       ft_sync <= 1'b0;
            frame_count <= 32'd0;
            stat_meta <= 6'd0;     stat_sync <= 6'd0;
            rxclk_d <= 1'b0;
            rxclk_edges <= 24'd0;
            dtype_meta <= 8'd0;    dtype_sync <= 8'd0;
            wc_meta <= 16'd0;      wc_sync <= 16'd0;
        end else begin
            cam_link_meta <= cam_link_i;
            cam_link_sync <= cam_link_meta;
            ft_meta <= cam_frame_toggle_i;
            ft_sync <= ft_meta;
            if (ft_meta ^ ft_sync) frame_count <= frame_count + 1'b1;
            stat_meta <= cam_status;
            stat_sync <= stat_meta;
            rxclk_d <= stat_sync[0];
            if (rxclk_edge) rxclk_edges <= rxclk_edges + 1'b1;
            dtype_meta <= data_type_i;
            dtype_sync <= dtype_meta;
            wc_meta <= word_count_i;
            wc_sync <= wc_meta;
        end
    end
    reg        irq_pending;    // set by each 1 Hz increment; cleared by W1C to 0x08
    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            counter   <= 32'd0;
            heartbeat <= 32'd0;
        end else begin
            if (tick_1hz) counter <= counter + 1'b1;
            heartbeat <= heartbeat + 1'b1;
        end
    end

    // ================= READ path (burst-capable) =================
    assign ARREADY = !rd_busy;
    wire ar_accept   = ARVALID && ARREADY;
    wire r_handshake = r_valid && RREADY;

    reg        rd_busy;      // a burst is in progress
    reg        r_valid;
    reg        r_last;
    reg [31:0] r_data;
    reg [1:0]  r_resp;
    reg [7:0]  rid_r;
    reg [0:0]  ruser_r;
    reg [31:0] r_addr;
    reg [7:0]  r_cnt;        // beats remaining
    reg        r_issingle;   // ARLEN==0 at accept
    reg [7:0]  arid_latch;

    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            rd_busy <= 1'b0; r_valid <= 1'b0; r_last <= 1'b0; r_data <= 32'd0;
            r_resp <= RESP_OKAY; rid_r <= 8'd0; ruser_r <= 1'b0; r_addr <= 32'd0;
            r_cnt <= 8'd0; r_issingle <= 1'b1; arid_latch <= 8'd0;
        end else begin
            // clear RVALID after a handshake
            if (r_handshake) r_valid <= 1'b0;

            // accept a new read address when idle
            if (ar_accept) begin
                r_addr    <= ARADDR;
                r_cnt     <= ARLEN + 8'd1;
                arid_latch<= ARID;
                r_issingle<= (ARLEN == 8'd0);
                rd_busy   <= 1'b1;
            end

            // present the next beat
            if (rd_busy && !r_valid) begin
                r_valid  <= 1'b1;
                r_last   <= (r_cnt == 8'd1);
                rid_r    <= arid_latch;
                ruser_r  <= ARUSER;
                case (r_addr[7:0])
                    REG_COUNTER:   begin r_data <= base + counter;   r_resp <= RESP_OKAY;   end
                    REG_BASE:      begin r_data <= base;      r_resp <= RESP_OKAY;   end
                    REG_IRQ_STATUS: begin r_data <= {31'd0, irq_pending}; r_resp <= RESP_OKAY; end
                    REG_HEARTBEAT: begin r_data <= heartbeat; r_resp <= RESP_OKAY;   end
                    REG_MBX0:      begin r_data <= {1'b0, wc_sync, dtype_sync, stat_sync, cam_link_sync}; r_resp <= RESP_OKAY; end
                    REG_MBX1:      begin r_data <= frame_count;            r_resp <= RESP_OKAY; end
                    REG_MBX2:      begin r_data <= {8'd0, rxclk_edges}; r_resp <= RESP_OKAY; end
                    REG_MBX3:      begin r_data <= mbx3; r_resp <= RESP_OKAY;   end
                    REG_MBX4:      begin r_data <= mbx4; r_resp <= RESP_OKAY;   end
                    default:       begin r_data <= 32'd0;
                                         r_resp <= r_issingle ? RESP_SLVERR : RESP_OKAY; end
                endcase
                r_addr <= r_addr + 32'd4;
                if (r_cnt == 8'd1) begin
                    rd_busy <= 1'b0;
                    r_cnt   <= 8'd0;
                end else begin
                    r_cnt <= r_cnt - 8'd1;
                end
            end
        end
    end

    assign RID    = rid_r;
    assign RDATA  = r_data;
    assign RRESP  = r_resp;
    assign RLAST  = r_last;
    assign RVALID = r_valid;
    assign RUSER  = ruser_r;

    // ================= WRITE path (burst-capable) =================
    assign AWREADY = !wr_busy;
    assign WREADY  = wr_busy;
    wire aw_accept = AWVALID && AWREADY;
    wire w_accept  = WVALID  && WREADY;

    reg        wr_busy;      // AW accepted, collecting W beats
    reg [31:0] w_addr;       // current beat address
    reg [7:0]  wid_latch;
    reg        w_start_ok;   // start address is a known register
    reg        b_valid;
    reg [1:0]  b_resp;
    reg [7:0]  bid_r;
    reg [0:0]  buser_r;

    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            wr_busy <= 1'b0; w_addr <= 32'd0; wid_latch <= 8'd0; base <= 32'd0;
            mbx3 <= 32'd0; mbx4 <= 32'd0;   // MBX0/1/2 hardware-owned
            w_start_ok <= 1'b1;
            b_valid <= 1'b0; b_resp <= RESP_OKAY; bid_r <= 8'd0; buser_r <= 1'b0;
        end else begin
            b_valid <= 1'b0;   // single-cycle B

            if (aw_accept) begin
                w_addr     <= AWADDR;
                wid_latch  <= AWID;
                w_start_ok <= (AWADDR[7:0] == REG_COUNTER)    ||
                              (AWADDR[7:0] == REG_BASE)       ||
                              (AWADDR[7:0] == REG_IRQ_STATUS) ||
                              (AWADDR[7:0] == REG_HEARTBEAT)  ||
                              (AWADDR[7:0] == REG_MBX0)       ||
                              (AWADDR[7:0] == REG_MBX1)       ||
                              (AWADDR[7:0] == REG_MBX2)       ||
                              (AWADDR[7:0] == REG_MBX3)       ||
                              (AWADDR[7:0] == REG_MBX4);
                wr_busy    <= 1'b1;
            end

            if (w_accept) begin
                // apply this W beat to the addressed register (base is RW)
                if (w_addr[7:0] == REG_BASE) begin
                    if (WSTRB[0]) base[7:0]   <= WDATA[7:0];
                    if (WSTRB[1]) base[15:8]  <= WDATA[15:8];
                    if (WSTRB[2]) base[23:16] <= WDATA[23:16];
                    if (WSTRB[3]) base[31:24] <= WDATA[31:24];
                end
                // MBX0/MBX1/MBX2 writes are accepted (OKAY) but ignored:
                // those offsets are hardware-driven camera status now.
                if (w_addr[7:0] == REG_MBX3) begin
                    if (WSTRB[0]) mbx3[7:0]   <= WDATA[7:0];
                    if (WSTRB[1]) mbx3[15:8]  <= WDATA[15:8];
                    if (WSTRB[2]) mbx3[23:16] <= WDATA[23:16];
                    if (WSTRB[3]) mbx3[31:24] <= WDATA[31:24];
                end
                if (w_addr[7:0] == REG_MBX4) begin
                    if (WSTRB[0]) mbx4[7:0]   <= WDATA[7:0];
                    if (WSTRB[1]) mbx4[15:8]  <= WDATA[15:8];
                    if (WSTRB[2]) mbx4[23:16] <= WDATA[23:16];
                    if (WSTRB[3]) mbx4[31:24] <= WDATA[31:24];
                end
                w_addr <= w_addr + 32'd4;
                if (WLAST) begin
                    wr_busy <= 1'b0;
                    b_valid <= 1'b1;
                    bid_r   <= wid_latch;
                    buser_r <= AWUSER;
                    b_resp  <= w_start_ok ? RESP_OKAY : RESP_SLVERR;
                end
            end
        end
    end

    assign BID    = bid_r;
    assign BRESP  = b_resp;
    assign BVALID = b_valid;
    assign BUSER  = buser_r;

    // ================= Interrupt (level, held until serviced) =================
    // MSS TRM: an H2F interrupt source must remain asserted until it is serviced, so
    // IRQ is a level, not a pulse. irq_pending is set by each 1 Hz increment and
    // cleared by a write-1-to-clear to REG_IRQ_STATUS. The set dominates a concurrent
    // clear so no increment is lost. The PLIC + the driver's request_irq() provide the
    // enable, so no counter-side enable mask is needed; IRQ is simply the pending level.
    wire irq_status_w1c = w_accept && (w_addr[7:0] == REG_IRQ_STATUS) && WSTRB[0] && WDATA[0];

    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            irq_pending <= 1'b0;
        end else begin
            if (tick_1hz)            irq_pending <= 1'b1;
            else if (irq_status_w1c) irq_pending <= 1'b0;
        end
    end

    assign IRQ = irq_pending;

    // ================= sim dump =================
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
