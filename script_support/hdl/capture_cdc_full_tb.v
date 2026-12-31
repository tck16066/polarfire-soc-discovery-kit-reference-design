`timescale 1ns/1ps
`default_nettype none

// capture_cdc_full_tb.v — directed full/empty test for capture_cdc.
//
// Phase 1 (fill): the reader clock is STOPPED (models a stalled sink that never
//   drains). Push DEPTH+EXTRA beats. Expect wfull to assert at exactly DEPTH and the
//   extra pushes to be blocked (push = wr_en & ~wfull), so the FIFO holds exactly
//   DEPTH beats with no corruption.
// Phase 2 (drain): resume rclk. Expect rempty to assert after DEPTH beats and the
//   stored beats to come out intact and in order.
//
// Reset note: the read-domain pointers only clear on a posedge rclk while rrst_n is
// low, so reset is applied with BOTH clocks running first; rclk is frozen only AFTER
// reset, otherwise rptr_gray stays X and the X propagates through the read->write
// synchronizer into rfull_cmp/wfull (this bit the first revision of this TB).

module capture_cdc_full_tb;
    localparam DATA_W = 64, KEEP_W = 8, USER_W = 16, DEPTH = 256;
    localparam ENTRY_W = DATA_W + KEEP_W + 1 + USER_W;
    localparam EXTRA = 20;

    reg wclk = 0, rclk = 0, wrst_n = 0, rrst_n = 0, wr_en = 0, rclk_on = 0;
    reg [DATA_W-1:0] wdata = 0;
    reg [KEEP_W-1:0] wkeep = 0;
    reg              wlast = 0;
    reg [USER_W-1:0] wuser = 0;
    wire             wfull, rvalid, rempty;
    wire [DATA_W-1:0] rdata;
    wire [KEEP_W-1:0] rkeep;
    wire             rlast;
    wire [USER_W-1:0] ruser;

    capture_cdc #(.DATA_W(DATA_W), .KEEP_W(KEEP_W), .USER_W(USER_W), .FIFO_DEPTH(DEPTH)) dut (
        .wclk(wclk), .wrst_n(wrst_n), .wr_en(wr_en),
        .wdata(wdata), .wkeep(wkeep), .wlast(wlast), .wuser(wuser), .wfull(wfull),
        .rclk(rclk), .rrst_n(rrst_n),
        .rdata(rdata), .rkeep(rkeep), .rlast(rlast), .ruser(ruser),
        .rvalid(rvalid), .rempty(rempty));

    always #5.714 wclk = ~wclk;                 // write clock ~87.5 MHz, free-running
    // Read clock: toggles every 5 ns only while rclk_on=1; held (frozen) while 0.
    always begin
        #5;
        if (rclk_on) rclk = ~rclk;
    end

    reg [ENTRY_W-1:0] exp [0:DEPTH-1];
    reg [ENTRY_W-1:0] act [0:DEPTH-1];
    integer i, cap = 0, errors = 0;

    always @(posedge rclk)
        if (rrst_n && rvalid && cap < DEPTH) begin
            act[cap] <= {ruser, rlast, rkeep, rdata};
            cap      <= cap + 1;
        end

    initial begin
        // ---- Reset with BOTH clocks running so every domain initializes ----
        wrst_n = 0; rrst_n = 0; rclk_on = 1;
        repeat (5) @(posedge wclk);
        repeat (5) @(posedge rclk);
        wrst_n = 1; rrst_n = 1;
        repeat (3) @(posedge wclk);
        repeat (3) @(posedge rclk);   // read domain normal; FIFO empty, nothing drained

        // ---- Phase 1: freeze the reader, fill the FIFO ----
        rclk_on = 0;
        repeat (2) @(posedge wclk);
        for (i = 0; i < DEPTH + EXTRA; i = i + 1) begin
            @(negedge wclk);
            wdata = {i[31:0], ~i[31:0]};
            wkeep = 8'hFF;
            wlast = (i % 50 == 49);
            wuser = i[USER_W-1:0];
            wr_en = 1;
            if (i < DEPTH) exp[i] = {wuser, wlast, wkeep, wdata};
        end
        @(negedge wclk);
        wr_en = 0;

        if (wfull !== 1'b1) begin
            $display("FAIL: wfull not asserted after %0d pushes (DEPTH=%0d) [wptr_bin=%0d wfull=%b]",
                     DEPTH + EXTRA, DEPTH, dut.wptr_bin, wfull);
            errors = errors + 1;
        end
        if (dut.wptr_bin !== DEPTH) begin
            $display("FAIL: wptr_bin=%0d, expected exactly DEPTH=%0d stored (overflow not blocked)",
                     dut.wptr_bin, DEPTH);
            errors = errors + 1;
        end

        // ---- Phase 2: resume the reader, drain ----
        rclk_on = 1;
        wait (cap >= DEPTH);
        repeat (10) @(posedge rclk);

        if (rempty !== 1'b1) begin
            $display("FAIL: rempty not asserted after drain");
            errors = errors + 1;
        end
        for (i = 0; i < DEPTH; i = i + 1)
            if (act[i] !== exp[i]) begin
                $display("FAIL: beat %0d mismatch got %h exp %h", i, act[i], exp[i]);
                errors = errors + 1;
                if (errors > 5) i = DEPTH;
            end

        if (errors == 0)
            $display("PASS: directed full/empty — wfull blocked overflow at DEPTH=%0d (%0d extra pushes dropped, no corruption), drained %0d beats intact in order, rempty asserted", DEPTH, EXTRA, DEPTH);
        else
            $display("FAIL: %0d error(s)", errors);
        $finish;
    end

    initial begin
        #1000000;
        $display("FAIL: timeout cap=%0d", cap);
        $finish;
    end
endmodule