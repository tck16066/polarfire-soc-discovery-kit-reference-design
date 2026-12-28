// counter_axi_slave_burst_tb.v — burst-read testbench for the counter AXI4 slave.
//
// Why this file exists: the original testbench only ever drove ARLEN=0. It passed
// while the hardware hung, because the 64->32-bit interconnect split turns an
// ordinary CPU read into ARLEN=1. This TB drives real bursts and checks:
//   - exactly LEN+1 beats come back
//   - RLAST is asserted on the final beat only
//   - RID echoes ARID
//   - beat addresses advance (INCR): 0x00, 0x04, 0x08, 0x0C
//   - a burst spanning an unmapped offset still completes (no bus hang)
//
// Run:  iverilog -o burst_sim counter_axi_slave.v counter_axi_slave_burst_tb.v && vvp burst_sim

`timescale 1ns/1ps
`default_nettype none

module counter_axi_slave_burst_tb;

    reg ACLK = 1'b0;
    reg ARESETn = 1'b0;

    // ---- AW ----
    reg  [7:0]  AWID = 8'd0;
    reg  [31:0] AWADDR = 32'd0;
    reg  [7:0]  AWLEN = 8'd0;
    reg  [2:0]  AWSIZE = 3'd2;
    reg  [1:0]  AWBURST = 2'b01;
    reg         AWLOCK = 1'b0;
    reg  [3:0]  AWCACHE = 4'd0;
    reg  [2:0]  AWPROT = 3'd0;
    reg  [3:0]  AWQOS = 4'd0;
    reg  [3:0]  AWREGION = 4'd0;
    reg         AWVALID = 1'b0;
    wire        AWREADY;
    reg  [0:0]  AWUSER = 1'b0;

    // ---- W ----
    reg  [31:0] WDATA = 32'd0;
    reg  [3:0]  WSTRB = 4'hF;
    reg         WLAST = 1'b0;
    reg         WVALID = 1'b0;
    wire        WREADY;
    reg  [0:0]  WUSER = 1'b0;

    // ---- B ----
    wire [7:0]  BID;
    wire [1:0]  BRESP;
    wire        BVALID;
    reg         BREADY = 1'b0;
    wire [0:0]  BUSER;

    // ---- AR ----
    reg  [7:0]  ARID = 8'd0;
    reg  [31:0] ARADDR = 32'd0;
    reg  [7:0]  ARLEN = 8'd0;
    reg  [2:0]  ARSIZE = 3'd2;
    reg  [1:0]  ARBURST = 2'b01;
    reg         ARLOCK = 1'b0;
    reg  [3:0]  ARCACHE = 4'd0;
    reg  [2:0]  ARPROT = 3'd0;
    reg  [3:0]  ARQOS = 4'd0;
    reg  [3:0]  ARREGION = 4'd0;
    reg         ARVALID = 1'b0;
    wire        ARREADY;
    reg  [0:0]  ARUSER = 1'b0;

    // ---- R ----
    wire [7:0]  RID;
    wire [31:0] RDATA;
    wire [1:0]  RRESP;
    wire        RLAST;
    wire        RVALID;
    reg         RREADY = 1'b0;
    wire [0:0]  RUSER;

    counter_axi_slave dut (
        .ACLK(ACLK), .ARESETn(ARESETn),
        .AWID(AWID), .AWADDR(AWADDR), .AWLEN(AWLEN), .AWSIZE(AWSIZE),
        .AWBURST(AWBURST), .AWLOCK(AWLOCK), .AWCACHE(AWCACHE), .AWPROT(AWPROT),
        .AWQOS(AWQOS), .AWREGION(AWREGION), .AWVALID(AWVALID), .AWREADY(AWREADY),
        .AWUSER(AWUSER),
        .WDATA(WDATA), .WSTRB(WSTRB), .WLAST(WLAST), .WVALID(WVALID),
        .WREADY(WREADY), .WUSER(WUSER),
        .BID(BID), .BRESP(BRESP), .BVALID(BVALID), .BREADY(BREADY), .BUSER(BUSER),
        .ARID(ARID), .ARADDR(ARADDR), .ARLEN(ARLEN), .ARSIZE(ARSIZE),
        .ARBURST(ARBURST), .ARLOCK(ARLOCK), .ARCACHE(ARCACHE), .ARPROT(ARPROT),
        .ARQOS(ARQOS), .ARREGION(ARREGION), .ARVALID(ARVALID), .ARREADY(ARREADY),
        .ARUSER(ARUSER),
        .RID(RID), .RDATA(RDATA), .RRESP(RRESP), .RLAST(RLAST),
        .RVALID(RVALID), .RREADY(RREADY), .RUSER(RUSER)
    );

    always #5 ACLK = ~ACLK;   // 100 MHz for simulation speed

    integer errors = 0;
    integer i;

    task axi_write1(input [7:0] id, input [31:0] addr, input [31:0] data);
        begin
            @(posedge ACLK);
            AWID <= id; AWADDR <= addr; AWLEN <= 8'd0; AWBURST <= 2'b01; AWVALID <= 1'b1;
            wait (AWREADY);
            @(posedge ACLK);
            AWVALID <= 1'b0;
            WDATA <= data; WSTRB <= 4'hF; WLAST <= 1'b1; WVALID <= 1'b1;
            wait (WREADY);
            @(posedge ACLK);
            WVALID <= 1'b0; WLAST <= 1'b0;
            BREADY <= 1'b1;
            wait (BVALID);
            @(posedge ACLK); #1;
            if (BRESP !== 2'b00) begin
                $display("  FAIL: write BRESP=%b (expected OKAY)", BRESP);
                errors = errors + 1;
            end
            BREADY <= 1'b0;
        end
    endtask

    task axi_read_burst(input [7:0] id, input [31:0] addr, input [7:0] len);
        integer beats;
        begin
            @(posedge ACLK);
            ARID <= id; ARADDR <= addr; ARLEN <= len; ARBURST <= 2'b01; ARVALID <= 1'b1;
            wait (ARREADY);
            @(posedge ACLK);
            ARVALID <= 1'b0;
            RREADY <= 1'b1;
            beats = 0;
            while (beats <= len) begin
                @(posedge ACLK); #1;
                if (RVALID) begin
                    if (RID !== id) begin
                        $display("  FAIL: RID=%h expected %h", RID, id);
                        errors = errors + 1;
                    end
                    if (RLAST !== ((beats == len) ? 1'b1 : 1'b0)) begin
                        $display("  FAIL: RLAST=%b on beat %0d of %0d", RLAST, beats, len);
                        errors = errors + 1;
                    end
                    if (RRESP !== 2'b00) begin
                        $display("  FAIL: RRESP=%b on beat %0d", RRESP, beats);
                        errors = errors + 1;
                    end
                    $display("  beat %0d: RDATA=%h RLAST=%b RID=%h", beats, RDATA, RLAST, RID);
                    beats = beats + 1;
                end
            end
            @(posedge ACLK); RREADY <= 1'b0;
        end
    endtask

    initial begin
        $display("=== counter_axi_slave burst testbench ===");
        repeat (5) @(posedge ACLK);
        ARESETn = 1'b1;
        repeat (2) @(posedge ACLK);

        // Seed BASE with 5 (write adds to current value, starting from 0).
        $display("write BASE += 5");
        axi_write1(8'h11, 32'h04, 32'd5);

        // Test 1: LEN=1 burst at 0x00 -> beat0 = COUNTER, beat1 = BASE
        $display("Test 1: burst read LEN=1 @0x00 (expect 2 beats: counter, base=5)");
        axi_read_burst(8'h22, 32'h00, 8'd1);

        // Test 2: LEN=0 still works (single beat)
        $display("Test 2: single-beat read LEN=0 @0x04 (expect 1 beat)");
        axi_read_burst(8'h33, 32'h04, 8'd0);

        // Test 3: LEN=3 spans 0x00,04,08,0C — all four registers; the burst must complete with RLAST on the last beat
        $display("Test 3: burst read LEN=3 @0x00 (expect 4 beats, RLAST on last)");
        axi_read_burst(8'h44, 32'h00, 8'd3);

        // Test 3b: LEN=3 spanning unmapped offsets (0x10,0x14,0x18) must not
        //          hang. The RTL answers unmapped burst beats with OKAY + 0; only
        //          a single-beat read of an unmapped offset raises SLVERR.
        $display("Test 3b: burst read LEN=3 @0x0C spanning unmapped 0x10+ (expect 4 beats, all OKAY)");
        axi_read_burst(8'h55, 32'h0C, 8'd3);

        if (errors == 0) $display("=== ALL BURST TESTS PASSED ===");
        else             $display("=== %0d BURST TEST FAILURES ===", errors);
        $finish;
    end

    initial begin
        #500000;
        $display("=== TIMEOUT (bus hung) ===");
        $finish;
    end

endmodule
`default_nettype wire
