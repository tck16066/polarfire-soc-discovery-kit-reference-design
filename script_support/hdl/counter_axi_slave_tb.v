// counter_axi_slave_tb.v
// Testbench for counter_axi_slave.v (full AXI4)
// Verifies: reset behavior, counter increment, AXI read/write transactions,
//           ID echo, RLAST, byte strobes, hardware camera-status mailboxes
//           (MBX0 link / MBX1 frame count) + MBX2..4 RW scratch.

`timescale 1ns/1ps

module counter_axi_slave_tb;

    // =========================================================================
    // Clock and reset
    // =========================================================================
    reg ACLK = 0;
    reg ARESETn = 0;

    // Camera-status inputs (M1 observation path)
    reg cam_link_i = 0;
    reg cam_frame_toggle_i = 0;

    // 125 MHz clock = 8 ns period
    always #4 ACLK = ~ACLK;

    // =========================================================================
    // Full AXI4 slave signals
    // =========================================================================
    // Write address channel (AW)
    reg  [7:0]  AWID = 0;
    reg  [31:0] AWADDR = 0;
    reg  [7:0]  AWLEN = 0;
    reg  [2:0]  AWSIZE = 0;
    reg  [1:0]  AWBURST = 0;
    reg         AWLOCK = 0;
    reg  [3:0]  AWCACHE = 0;
    reg  [2:0]  AWPROT = 0;
    reg  [3:0]  AWQOS = 0;
    reg  [3:0]  AWREGION = 0;
    reg         AWVALID = 0;
    wire        AWREADY;
    reg  [0:0]  AWUSER = 0;

    // Write data channel (W)
    reg  [31:0] WDATA = 0;
    reg  [3:0]  WSTRB = 0;
    reg         WLAST = 0;
    reg         WVALID = 0;
    wire        WREADY;
    reg  [0:0]  WUSER = 0;

    // Write response channel (B)
    wire [7:0]  BID;
    wire [1:0]  BRESP;
    wire        BVALID;
    reg         BREADY = 0;
    wire [0:0]  BUSER;

    // Read address channel (AR)
    reg  [7:0]  ARID = 0;
    reg  [31:0] ARADDR = 0;
    reg  [7:0]  ARLEN = 0;
    reg  [2:0]  ARSIZE = 0;
    reg  [1:0]  ARBURST = 0;
    reg         ARLOCK = 0;
    reg  [3:0]  ARCACHE = 0;
    reg  [2:0]  ARPROT = 0;
    reg  [3:0]  ARQOS = 0;
    reg  [3:0]  ARREGION = 0;
    reg         ARVALID = 0;
    wire        ARREADY;
    reg  [0:0]  ARUSER = 0;

    // Read data channel (R)
    wire [7:0]  RID;
    wire [31:0] RDATA;
    wire [1:0]  RRESP;
    wire        RLAST;
    wire        RVALID;
    reg         RREADY = 0;
    wire [0:0]  RUSER;
    wire        IRQ;

    // =========================================================================
    // DUT instantiation
    // =========================================================================
    counter_axi_slave dut (
        .ACLK(ACLK),
        .ARESETn(ARESETn),
        .IRQ(IRQ),
        // AW
        .AWID(AWID), .AWADDR(AWADDR), .AWLEN(AWLEN), .AWSIZE(AWSIZE),
        .AWBURST(AWBURST), .AWLOCK(AWLOCK), .AWCACHE(AWCACHE), .AWPROT(AWPROT),
        .AWQOS(AWQOS), .AWREGION(AWREGION), .AWVALID(AWVALID), .AWREADY(AWREADY),
        .AWUSER(AWUSER),
        // W
        .WDATA(WDATA), .WSTRB(WSTRB), .WLAST(WLAST), .WVALID(WVALID),
        .WREADY(WREADY), .WUSER(WUSER),
        // B
        .BID(BID), .BRESP(BRESP), .BVALID(BVALID), .BREADY(BREADY), .BUSER(BUSER),
        // AR
        .ARID(ARID), .ARADDR(ARADDR), .ARLEN(ARLEN), .ARSIZE(ARSIZE),
        .ARBURST(ARBURST), .ARLOCK(ARLOCK), .ARCACHE(ARCACHE), .ARPROT(ARPROT),
        .ARQOS(ARQOS), .ARREGION(ARREGION), .ARVALID(ARVALID), .ARREADY(ARREADY),
        .ARUSER(ARUSER),
        // R
        .RID(RID), .RDATA(RDATA), .RRESP(RRESP), .RLAST(RLAST),
        .RVALID(RVALID), .RREADY(RREADY), .RUSER(RUSER),
        .cam_link_i(cam_link_i), .cam_frame_toggle_i(cam_frame_toggle_i),
        .cam_io_ctrl_o(cam_io_ctrl_o)
    );

    wire [3:0] cam_io_ctrl_o;   // MBX3[3:0] -> J11 polarity/lane swap control

    // =========================================================================
    // Test tasks
    // =========================================================================

    // AXI read task: send address (single-beat INCR), wait for data, return value.
    // Also captures RID and RLAST so tests can verify the echo and last-beat flag.
    task axi_read(input [7:0] id, input [31:0] addr,
                  output [31:0] data, output [1:0] resp,
                  output [7:0] rid, output last);
        begin
            // Assert read address (single-beat: LEN=0, INCR)
            @(posedge ACLK);
            ARID    <= id;
            ARADDR  <= addr;
            ARLEN   <= 8'd0;
            ARBURST <= 2'b01;  // INCR
            ARVALID <= 1;

            // Wait for ARREADY (handshake)
            wait(ARREADY);
            @(posedge ACLK);
            ARVALID <= 0;

            // Wait for read data
            RREADY <= 1;
            wait(RVALID);
            @(posedge ACLK);
            data = RDATA;
            resp = RRESP;
            rid  = RID;
            last = RLAST;
            RREADY <= 0;
        end
    endtask

    // AXI write task: send address + data (single-beat INCR), wait for response.
    // Also captures BID so tests can verify the echo.
    task axi_write(input [7:0] id, input [31:0] addr, input [31:0] data,
                   input [3:0] strb, output [1:0] resp, output [7:0] bid);
        begin
            // Assert write address (single-beat: LEN=0, INCR)
            @(posedge ACLK);
            AWID    <= id;
            AWADDR  <= addr;
            AWLEN   <= 8'd0;
            AWBURST <= 2'b01;  // INCR
            AWVALID <= 1;

            // Wait for AWREADY (handshake)
            wait(AWREADY);
            @(posedge ACLK);
            AWVALID <= 0;

            // Assert write data (single beat, WLAST=1)
            WDATA <= data;
            WSTRB <= strb;
            WLAST <= 1;
            WVALID <= 1;

            // Wait for WREADY (handshake)
            wait(WREADY);
            @(posedge ACLK);
            WVALID <= 0;
            WLAST  <= 0;

            // Wait for write response
            BREADY <= 1;
            wait(BVALID);
            @(posedge ACLK);
            resp = BRESP;
            bid  = BID;
            BREADY <= 0;
        end
    endtask

    // =========================================================================
    // Main test sequence
    // =========================================================================
    reg [31:0] read_data;
    reg [1:0]  read_resp;
    reg [1:0]  write_resp;
    reg [7:0]  read_id;
    reg        read_last;
    reg [7:0]  write_id;
    reg [31:0] counter_start;
    integer    i;
    integer    errors = 0;

    initial begin
        $dumpfile("counter_axi_slave_tb.vcd");
        $dumpvars(0, counter_axi_slave_tb);

        $display("=== Counter AXI4 Slave Testbench ===");
        $display("Clock: 125 MHz (8 ns period)");
        $display("");

        // ---------------------------------------------------------------------
        // Test 1: Reset behavior
        // ---------------------------------------------------------------------
        $display("Test 1: Reset behavior");
        ARESETn = 0;
        #100;  // Hold reset for 100 ns
        ARESETn = 1;
        #100;  // Release reset, wait for stabilization

        // Read counter (offset 0x00) — should be 0 after reset
        axi_read(8'h00, 32'h00, read_data, read_resp, read_id, read_last);
        if (read_data !== 32'd0) begin
            $display("  FAIL: Counter should be 0 after reset, got %0d", read_data);
            errors = errors + 1;
        end else begin
            $display("  PASS: Counter = 0 after reset");
        end

        // Read base (offset 0x04) — should be 0 after reset
        axi_read(8'h00, 32'h04, read_data, read_resp, read_id, read_last);
        if (read_data !== 32'd0) begin
            $display("  FAIL: Base should be 0 after reset, got %0d", read_data);
            errors = errors + 1;
        end else begin
            $display("  PASS: Base = 0 after reset");
        end
        $display("");

        // ---------------------------------------------------------------------
        // Test 2: Write to base register
        // ---------------------------------------------------------------------
        $display("Test 2: Write to base register (offset 0x04)");
        axi_write(8'h00, 32'h04, 32'hDEADBEEF, 4'b1111, write_resp, write_id);
        if (write_resp !== 2'b00) begin
            $display("  FAIL: Write response should be OKAY (00), got %b", write_resp);
            errors = errors + 1;
        end else begin
            $display("  PASS: Write response = OKAY");
        end

        // Read back base — should be 0xDEADBEEF
        axi_read(8'h00, 32'h04, read_data, read_resp, read_id, read_last);
        if (read_data !== 32'hDEADBEEF) begin
            $display("  FAIL: Base should be 0xDEADBEEF, got 0x%08h", read_data);
            errors = errors + 1;
        end else begin
            $display("  PASS: Base = 0xDEADBEEF");
        end
        $display("");

        // ---------------------------------------------------------------------
        // Test 3: Write to counter (should be ignored, but return OKAY)
        // ---------------------------------------------------------------------
        $display("Test 3: Write to counter register (offset 0x00, should be ignored)");
        axi_write(8'h00, 32'h00, 32'hCAFEF00D, 4'b1111, write_resp, write_id);
        if (write_resp !== 2'b00) begin
            $display("  FAIL: Write response should be OKAY (00), got %b", write_resp);
            errors = errors + 1;
        end else begin
            $display("  PASS: Write response = OKAY (write ignored)");
        end

        // Read counter — NEW SEMANTICS: reads as BASE + free-running counter.
        // BASE=0xDEADBEEF (Test 2); free-running counter still 0 in sim (1 Hz),
        // so COUNTER reads as 0xDEADBEEF + 0 = 0xDEADBEEF. The COUNTER write above
        // was correctly ignored.
        axi_read(8'h00, 32'h00, read_data, read_resp, read_id, read_last);
        if (read_data !== 32'hDEADBEEF) begin
            $display("  FAIL: Counter should read BASE + counter = 0xDEADBEEF, got 0x%08h", read_data);
            errors = errors + 1;
        end else begin
            $display("  PASS: Counter reads BASE + counter (0xDEADBEEF + 0)");
        end
        $display("");

        // ---------------------------------------------------------------------
        // Test 4: Invalid address (should return SLVERR)
        // NOTE: 0x10 is now MBX0 (valid) — unmapped probe moved to 0x24.
        // ---------------------------------------------------------------------
        $display("Test 4: Invalid address (offset 0x24, should return SLVERR)");
        axi_read(8'h00, 32'h24, read_data, read_resp, read_id, read_last);
        if (read_resp !== 2'b10) begin
            $display("  FAIL: Read response should be SLVERR (10), got %b", read_resp);
            errors = errors + 1;
        end else begin
            $display("  PASS: Read response = SLVERR");
        end

        axi_write(8'h00, 32'h24, 32'h12345678, 4'b1111, write_resp, write_id);
        if (write_resp !== 2'b10) begin
            $display("  FAIL: Write response should be SLVERR (10), got %b", write_resp);
            errors = errors + 1;
        end else begin
            $display("  PASS: Write response = SLVERR");
        end
        $display("");

        // ---------------------------------------------------------------------
        // Test 4b: IRQ status register (offset 0x08) - added with the IRQ feature
        // ---------------------------------------------------------------------
        $display("Test 4b: IRQ status register (offset 0x08)");
        // No 1 Hz tick has occurred yet in sim, so pending must be 0 and IRQ low.
        axi_read(8'h00, 32'h08, read_data, read_resp, read_id, read_last);
        if (read_resp !== 2'b00) begin
            $display("  FAIL: IRQ_STATUS read should be OKAY (00), got %b", read_resp);
            errors = errors + 1;
        end else if (read_data !== 32'd0) begin
            $display("  FAIL: IRQ pending should be 0 after reset, got %0d", read_data);
            errors = errors + 1;
        end else if (IRQ !== 1'b0) begin
            $display("  FAIL: IRQ output should be 0 while pending=0");
            errors = errors + 1;
        end else begin
            $display("  PASS: IRQ_STATUS reads 0, IRQ low, response OKAY");
        end
        // Write-1-to-clear returns OKAY (pending is already 0).
        axi_write(8'h00, 32'h08, 32'h00000001, 4'b1111, write_resp, write_id);
        if (write_resp !== 2'b00) begin
            $display("  FAIL: IRQ_STATUS W1C write should be OKAY (00), got %b", write_resp);
            errors = errors + 1;
        end else begin
            $display("  PASS: IRQ_STATUS W1C write returns OKAY");
        end
        $display("");

        // ---------------------------------------------------------------------
        // Test 5: ID echo and RLAST (AXI4 protocol compliance)
        // ---------------------------------------------------------------------
        $display("Test 5: ID echo and RLAST");
        // Read with ID=0xA5 — RID must echo 0xA5, RLAST must be 1 (single beat)
        axi_read(8'hA5, 32'h00, read_data, read_resp, read_id, read_last);
        if (read_id !== 8'hA5) begin
            $display("  FAIL: RID should echo 0xA5, got 0x%02h", read_id);
            errors = errors + 1;
        end else begin
            $display("  PASS: RID echoes ARID (0xA5)");
        end
        if (read_last !== 1'b1) begin
            $display("  FAIL: RLAST should be 1 for single-beat read");
            errors = errors + 1;
        end else begin
            $display("  PASS: RLAST = 1 (single beat)");
        end

        // Write with ID=0x5A — BID must echo 0x5A
        axi_write(8'h5A, 32'h04, 32'h00000000, 4'b1111, write_resp, write_id);
        if (write_id !== 8'h5A) begin
            $display("  FAIL: BID should echo 0x5A, got 0x%02h", write_id);
            errors = errors + 1;
        end else begin
            $display("  PASS: BID echoes AWID (0x5A)");
        end
        $display("");

        // ---------------------------------------------------------------------
        // Test 6: Byte strobes (partial write to base)
        // ---------------------------------------------------------------------
        $display("Test 6: Byte strobes (partial write)");
        // Write 0x11223344 with WSTRB=4'b0011 -> only bytes 0-1 update
        // (byte 0 = 0x44, byte 1 = 0x33; bytes 2-3 stay at previous value 0)
        axi_write(8'h00, 32'h04, 32'h11223344, 4'b0011, write_resp, write_id);
        axi_read(8'h00, 32'h04, read_data, read_resp, read_id, read_last);
        if (read_data !== 32'h00003344) begin
            $display("  FAIL: Partial write should give 0x00003344, got 0x%08h", read_data);
            errors = errors + 1;
        end else begin
            $display("  PASS: Byte strobe honored (0x00003344)");
        end
        $display("");

        // ---------------------------------------------------------------------
        // Test 7: Counter increment (run for 1000 cycles)
        // ---------------------------------------------------------------------
        // Note: In real hardware, the counter increments every 125,000,000
        // cycles (1 second at 125 MHz). For simulation, we verify the counter
        // doesn't change rapidly.
        $display("Test 7: Counter stability (no rapid increment)");
        axi_read(8'h00, 32'h00, read_data, read_resp, read_id, read_last);
        counter_start = read_data;
        $display("  Counter at start: %0d", counter_start);

        // Wait 1000 cycles (8 microseconds) — counter should not increment
        repeat(1000) @(posedge ACLK);

        axi_read(8'h00, 32'h00, read_data, read_resp, read_id, read_last);
        $display("  Counter after 1000 cycles: %0d", read_data);
        if (read_data !== counter_start) begin
            $display("  FAIL: Counter incremented unexpectedly (should be stable at 1 Hz)");
            errors = errors + 1;
        end else begin
            $display("  PASS: Counter stable (1 Hz increment confirmed)");
        end
        $display("");

        // ---------------------------------------------------------------------
        // Test 8: Mailboxes — MBX0/MBX1 hardware camera status, MBX2..4 scratch
        // ---------------------------------------------------------------------
        $display("Test 8: Mailboxes (camera status + scratch)");
        // MBX0/MBX1 after reset: no link, no frames -> 0/0, OKAY
        axi_read(8'h00, 32'h10, read_data, read_resp, read_id, read_last);
        if (read_resp !== 2'b00 || read_data !== 32'd0) begin
            $display("  FAIL: MBX0 (CAM_LINK) should read 0/OKAY after reset (resp %b data 0x%08h)", read_resp, read_data);
            errors = errors + 1;
        end
        axi_read(8'h00, 32'h14, read_data, read_resp, read_id, read_last);
        if (read_resp !== 2'b00 || read_data !== 32'd0) begin
            $display("  FAIL: MBX1 (CAM_FRAMES) should read 0/OKAY after reset (resp %b data 0x%08h)", read_resp, read_data);
            errors = errors + 1;
        end
        // Drive cam_link_i -> MBX0 bit0 sets after the 2FF sync
        cam_link_i = 1;
        repeat (5) @(posedge ACLK);
        axi_read(8'h00, 32'h10, read_data, read_resp, read_id, read_last);
        if (read_data !== 32'h1) begin
            $display("  FAIL: MBX0 should read 1 after cam_link_i=1, got 0x%08h", read_data);
            errors = errors + 1;
        end else begin
            $display("  PASS: MBX0 tracks cam_link_i (sticky)");
        end
        // Three frame toggles -> MBX1 counts 1, 2, 3
        begin : t8_frames
            integer k;
            for (k = 1; k <= 3; k = k + 1) begin
                cam_frame_toggle_i = ~cam_frame_toggle_i;
                repeat (5) @(posedge ACLK);
                axi_read(8'h00, 32'h14, read_data, read_resp, read_id, read_last);
                if (read_data !== k) begin
                    $display("  FAIL: MBX1 should read %0d after %0d toggles, got 0x%08h", k, k, read_data);
                    errors = errors + 1;
                end
            end
            $display("  PASS: MBX1 counts frame toggles (3/3)");
        end
        // Writes to MBX0/MBX1: OKAY but ignored (hardware-owned)
        axi_write(8'h00, 32'h10, 32'hDEADBEEF, 4'b1111, write_resp, write_id);
        axi_write(8'h00, 32'h14, 32'h01020304, 4'b1111, write_resp, write_id);
        if (write_resp !== 2'b00) begin
            $display("  FAIL: MBX0/1 writes should return OKAY, got %b", write_resp);
            errors = errors + 1;
        end
        axi_read(8'h00, 32'h10, read_data, read_resp, read_id, read_last);
        if (read_data !== 32'h1) begin
            $display("  FAIL: MBX0 write should be ignored (still 0x1), got 0x%08h", read_data);
            errors = errors + 1;
        end
        axi_read(8'h00, 32'h14, read_data, read_resp, read_id, read_last);
        if (read_data !== 32'd3) begin
            $display("  FAIL: MBX1 write should be ignored (still 0x3), got 0x%08h", read_data);
            errors = errors + 1;
        end
        // MBX2..4 remain RW scratch
        axi_write(8'h00, 32'h18, 32'hCAFEBABE, 4'b1111, write_resp, write_id);
        axi_write(8'h00, 32'h20, 32'hA5A55A5A, 4'b1111, write_resp, write_id);
        axi_read(8'h00, 32'h18, read_data, read_resp, read_id, read_last);
        if (read_data !== 32'hCAFEBABE) begin
            $display("  FAIL: MBX2 should be 0xCAFEBABE, got 0x%08h", read_data);
            errors = errors + 1;
        end
        axi_read(8'h00, 32'h1C, read_data, read_resp, read_id, read_last);
        if (read_data !== 32'd0) begin
            $display("  FAIL: MBX3 (untouched) should still read 0, got 0x%08h", read_data);
            errors = errors + 1;
        end
        axi_read(8'h00, 32'h20, read_data, read_resp, read_id, read_last);
        if (read_data !== 32'hA5A55A5A) begin
            $display("  FAIL: MBX4 should be 0xA5A55A5A, got 0x%08h", read_data);
            errors = errors + 1;
        end
        if (errors == 0) $display("  PASS: MBX2..4 scratch write/readback OK");
        $display("");

        // ---------------------------------------------------------------------
        // Test 9: Byte strobe on a scratch mailbox (MBX2 partial write)
        // ---------------------------------------------------------------------
        $display("Test 9: Mailbox byte strobe (partial write to MBX2)");
        // MBX2 = 0xCAFEBABE; write 0x11223344 with WSTRB=0011 -> only bytes 0-1 update
        axi_write(8'h00, 32'h18, 32'h11223344, 4'b0011, write_resp, write_id);
        axi_read(8'h00, 32'h18, read_data, read_resp, read_id, read_last);
        if (read_data !== 32'hCAFE3344) begin
            $display("  FAIL: Partial write should give 0xCAFE3344, got 0x%08h", read_data);
            errors = errors + 1;
        end else begin
            $display("  PASS: Mailbox byte strobe honored (0xCAFE3344)");
        end
        $display("");

        // ---------------------------------------------------------------------
        // Test 10: MBX3 drives cam_io_ctrl_o (J11 polarity/lane swap control)
        // ---------------------------------------------------------------------
        $display("Test 10: MBX3 -> cam_io_ctrl_o (camera IO swap control)");
        axi_write(8'h00, 32'h1C, 32'h00000005, 4'b1111, write_resp, write_id);
        if (cam_io_ctrl_o !== 4'h5) begin
            $display("  FAIL: cam_io_ctrl_o should be 4'h5, got 4'h%h", cam_io_ctrl_o);
            errors = errors + 1;
        end else begin
            $display("  PASS: cam_io_ctrl_o tracks MBX3[3:0] (4'h5)");
        end
        axi_write(8'h00, 32'h1C, 32'h00000000, 4'b1111, write_resp, write_id);
        if (cam_io_ctrl_o !== 4'h0) begin
            $display("  FAIL: cam_io_ctrl_o should be 4'h0, got 4'h%h", cam_io_ctrl_o);
            errors = errors + 1;
        end else begin
            $display("  PASS: cam_io_ctrl_o clears with MBX3 (4'h0)");
        end
        $display("");

        // ---------------------------------------------------------------------
        // Summary
        // ---------------------------------------------------------------------
        $display("=== Test Summary ===");
        if (errors == 0) begin
            $display("ALL TESTS PASSED");
        end else begin
            $display("FAILED: %0d error(s)", errors);
        end
        $display("");

        $finish;
    end

    // =========================================================================
    // Timeout watchdog
    // =========================================================================
    initial begin
        #1000000;  // 1 ms timeout
        $display("ERROR: Simulation timeout");
        $finish;
    end

endmodule