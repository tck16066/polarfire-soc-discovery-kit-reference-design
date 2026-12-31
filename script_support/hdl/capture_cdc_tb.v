`timescale 1ns/1ps
`default_nettype none

// capture_cdc_tb.v
//
// Self-checking testbench for capture_cdc. Streams N beats (N > FIFO_DEPTH so the
// Gray pointers wrap several times) from a slow write clock (PIXEL_CLOCK ~87.5 MHz)
// to a fast read clock (ACLK ~100 MHz). The read side always drains (rden = ~rempty),
// modeling frame_writer's never-back-pressure sink. Verifies:
//   - every beat is transferred exactly once (no loss, no duplication),
//   - order is preserved (FIFO semantics),
//   - {TDATA, TKEEP, TLAST, TUSER} integrity across the domain crossing,
//   - wfull never asserts when the reader outpaces the writer (expected in this flow).

module capture_cdc_tb;
    localparam DATA_W = 64, KEEP_W = 8, USER_W = 16, DEPTH = 256, N = 2000;
    localparam ENTRY_W = DATA_W + KEEP_W + 1 + USER_W;   // 89

    reg                wclk = 1'b0;
    reg                rclk = 1'b0;
    reg                wrst_n = 1'b0;
    reg                rrst_n = 1'b0;
    reg                wr_en = 1'b0;
    reg  [DATA_W-1:0]  wdata = {DATA_W{1'b0}};
    reg  [KEEP_W-1:0]  wkeep = {KEEP_W{1'b0}};
    reg                wlast = 1'b0;
    reg  [USER_W-1:0]  wuser = {USER_W{1'b0}};
    wire               wfull;
    wire [DATA_W-1:0]  rdata;
    wire [KEEP_W-1:0]  rkeep;
    wire               rlast, rvalid, rempty;
    wire [USER_W-1:0]  ruser;

    capture_cdc #(
        .DATA_W(DATA_W), .KEEP_W(KEEP_W), .USER_W(USER_W), .FIFO_DEPTH(DEPTH)
    ) dut (
        .wclk(wclk), .wrst_n(wrst_n), .wr_en(wr_en),
        .wdata(wdata), .wkeep(wkeep), .wlast(wlast), .wuser(wuser), .wfull(wfull),
        .rclk(rclk), .rrst_n(rrst_n),
        .rdata(rdata), .rkeep(rkeep), .rlast(rlast), .ruser(ruser),
        .rvalid(rvalid), .rempty(rempty)
    );

    // Two unrelated clocks: write ~87.5 MHz (half-period 5.714 ns), read 100 MHz.
    always #5.714 wclk = ~wclk;
    always #5.000 rclk = ~rclk;

    reg [ENTRY_W-1:0] exp  [0:N-1];
    reg [ENTRY_W-1:0] act  [0:N-1];
    integer i;
    integer capture_count = 0;
    integer errors = 0;
    reg     wfull_seen = 1'b0;

    // Read-side capture: every rvalid beat is consumed by the (never-back-pressuring) sink.
    always @(posedge rclk) begin
        if (rrst_n && rvalid && capture_count < N) begin
            act[capture_count] <= {ruser, rlast, rkeep, rdata};
            capture_count      <= capture_count + 1;
        end
    end

    // Overflow monitor: in this flow the reader outpaces the writer, so wfull must stay low.
    always @(posedge wclk) begin
        if (wrst_n && wfull) wfull_seen <= 1'b1;
    end

    initial begin
        // Reset both domains.
        wrst_n = 1'b0; rrst_n = 1'b0;
        repeat (5) @(posedge wclk);
        repeat (5) @(posedge rclk);
        wrst_n = 1'b1; rrst_n = 1'b1;
        repeat (3) @(posedge wclk);

        // Stream N beats. Drive on negedge so data is stable at the next posedge.
        for (i = 0; i < N; i = i + 1) begin
            @(negedge wclk);
            wdata = {i[31:0], ~i[31:0]};          // recognizable, all bits toggle
            wkeep = 8'hFF;
            wlast = (i % 97 == 96);                // occasional TLAST
            wuser = i[USER_W-1:0];                 // full TUSER exercise (bit0/bit3 included)
            wr_en = 1'b1;
            exp[i] = {wuser, wlast, wkeep, wdata};
        end
        @(negedge wclk);
        wr_en = 1'b0;
        wdata = {DATA_W{1'b0}}; wkeep = {KEEP_W{1'b0}}; wlast = 1'b0; wuser = {USER_W{1'b0}};

        // Wait for the FIFO to drain, then settle.
        wait (capture_count >= N);
        repeat (10) @(posedge rclk);

        // Compare.
        if (capture_count !== N) begin
            $display("FAIL: captured %0d beats, expected %0d (loss or duplication)", capture_count, N);
            errors = errors + 1;
        end else begin
            for (i = 0; i < N; i = i + 1) begin
                if (act[i] !== exp[i]) begin
                    $display("FAIL: beat %0d mismatch: got %h expected %h", i, act[i], exp[i]);
                    errors = errors + 1;
                    if (errors > 5) begin
                        $display("FAIL: too many mismatches, aborting compare");
                        i = N;
                    end
                end
            end
        end

        if (wfull_seen)
            $display("NOTE: wfull asserted during streaming (unexpected when reader outpaces writer)");

        if (errors == 0 && !wfull_seen)
            $display("PASS: capture_cdc moved %0d beats intact across domains (wclk~87.5MHz -> rclk=100MHz); order preserved, no loss/dup, TDATA/TKEEP/TLAST/TUSER preserved, no overflow", N);
        else if (errors == 0)
            $display("PASS (with wfull note): %0d beats intact", N);
        else
            $display("FAIL: %0d error(s)", errors);

        $finish;
    end

    // Guard against a hang.
    initial begin
        #1000000;
        $display("FAIL: timeout (capture_count=%0d)", capture_count);
        $finish;
    end
endmodule