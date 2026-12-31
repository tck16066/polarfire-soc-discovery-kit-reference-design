`timescale 1ns/1ps
`default_nettype none

// capture_path_tb.v
//
// End-to-end integration testbench for the capture chain wired into the
// fabric:  decoder model (PIXEL_CLOCK, AXI4-Stream) -> capture_cdc_raw10
// (64-bit beat in / 10-bit pixel out) -> capture_packer (ACLK) -> [frame_writer].
//
// The decoder model reproduces the REAL mipicsi2rxdecoderPF 6.0.0 G_FORMAT=1
// beat geometry (verified from the core generator output): TDATA_O[63:0] with
// the RAW10 pixel in [9:0] (UG DS50003472 §6.3 Example B), TKEEP_O[7:0] all
// ones, TUSER_O[3:0] with [0]=SOF and [3]=frame valid, TVALID_O source-valid,
// TLAST_O per-line.
//
// The decoder model emits two 32-pixel frames separated by a blanking gap.
// Checks: 10 packed beats total (2 frames x 5), SOF tags only the first beat of
// each frame, frame-valid is held across all beats, frame 0's 40 bytes match the
// expected MIPI RAW10 packing, and wfull never asserts.  Pure Verilog-2005.

module capture_path_tb;

    localparam integer PIX_W  = 10;
    localparam integer PPF    = 32;     // pixels per (test) frame
    localparam integer NFRAME = 2;

    // ---- clocks: PIXEL_CLOCK ~90.9 MHz (write), ACLK 100 MHz (read) ----
    reg wclk = 1'b0;
    reg rclk = 1'b0;
    always #5.5 wclk = ~wclk;   // 11 ns  (~90.9 MHz, slower than ACLK)
    always #5   rclk = ~rclk;   // 10 ns  (100 MHz)

    // ---- resets ----
    reg wrst_n, rrst_n, rst_n;

    // ---- decoder model -> capture_cdc_raw10 write side (64-bit AXI4-Stream) ----
    reg              wr_en;
    reg  [63:0]      wdata;
    reg  [7:0]       wkeep;
    reg              wlast;
    reg  [3:0]       wuser;
    wire             wfull;

    // ---- capture_cdc_raw10 read side -> capture_packer ----
    wire [PIX_W-1:0] rdata;
    wire [7:0]       rkeep;
    wire             rlast;
    wire [15:0]      ruser;
    wire             rvalid;
    wire             rempty;

    // ---- capture_packer output (to frame_writer in hardware) ----
    wire [63:0] TDATA_O;
    wire [7:0]  TKEEP_O;
    wire        TLAST_O;
    wire [15:0] TUSER_O;
    wire        TVALID_O;

    capture_cdc_raw10 u_cdc (
        .wclk   (wclk),
        .wrst_n (wrst_n),
        .wr_en  (wr_en),
        .wdata  (wdata),
        .wkeep  (wkeep),
        .wlast  (wlast),
        .wuser  (wuser),
        .wfull  (wfull),
        .rclk   (rclk),
        .rrst_n (rrst_n),
        .rdata  (rdata),
        .rkeep  (rkeep),
        .rlast  (rlast),
        .ruser  (ruser),
        .rvalid (rvalid),
        .rempty (rempty)
    );

    capture_packer #(
        .PIX_W            (PIX_W),
        .BYTE_FIFO_DEPTH  (32),
        .PIXELS_PER_FRAME (PPF)
    ) u_packer (
        .clk      (rclk),
        .rst_n    (rst_n),
        .TDATA_I  (rdata),
        .TVALID_I (rvalid),
        .TUSER_I  (ruser),
        .TDATA_O  (TDATA_O),
        .TKEEP_O  (TKEEP_O),
        .TLAST_O  (TLAST_O),
        .TUSER_O  (TUSER_O),
        .TVALID_O (TVALID_O)
    );

    // ---- beat collector (ACLK domain) ----
    integer beat_count = 0;
    reg [63:0] beats  [0:63];
    reg [15:0] btuser [0:63];
    always @(posedge rclk) begin
        if (TVALID_O === 1'b1 && beat_count < 64) begin
            beats[beat_count]  = TDATA_O;
            btuser[beat_count] = TUSER_O;
            beat_count         = beat_count + 1;
        end
    end

    // ---- overflow monitor ----
    integer overflow = 0;
    always @(posedge wclk) if (wfull === 1'b1) overflow = overflow + 1;

    // ---- fed pixels + check scratch (module level: keeps loops Verilog-2005) ----
    reg [PIX_W-1:0] fed_px [0:NFRAME*PPF-1];
    reg [7:0] exp_bytes [0:39];
    reg [7:0] rec_bytes [0:39];
    integer chk_b, chk_k, chk_g;
    integer chk_P0, chk_P1, chk_P2, chk_P3;
    integer errors = 0;

    // ---- decoder model: one frame of PPF pixels + a blanking gap ----
    // Real decoder geometry: pixel in TDATA[9:0], TKEEP all-ones, TUSER[3:0].
    task send_frame(input integer f);
        integer i;
        reg [PIX_W-1:0] px;
        begin
            for (i = 0; i < PPF; i = i + 1) begin
                @(negedge wclk);
                px                 = ((f*PPF + i)*37 + 11) & 10'h3FF;
                fed_px[f*PPF + i]  = px;
                wr_en  = 1'b1;
                wdata  = {54'd0, px};              // pixel in [9:0]
                wkeep  = 8'hFF;
                wlast  = (i == PPF-1);             // line-end on the last pixel
                wuser  = (i == 0) ? 4'h9 : 4'h8;   // [0]SOF first, [3]valid
            end
            @(negedge wclk);
            wr_en = 1'b0; wuser = 4'd0; wlast = 1'b0;   // blanking gap
            repeat (12) @(negedge wclk);
        end
    endtask

    // ---------------- main ----------------
    initial begin
        wrst_n = 1'b0; rrst_n = 1'b0; rst_n = 1'b0;
        wr_en  = 1'b0; wdata = 64'd0; wkeep = 8'd0; wlast = 1'b0; wuser = 4'd0;

        // reset with BOTH clocks running (the capture_cdc full-TB lesson)
        repeat (6) @(posedge wclk);
        @(negedge wclk);
        wrst_n = 1'b1; rrst_n = 1'b1; rst_n = 1'b1;

        send_frame(0);
        send_frame(1);

        // let the CDC + packer fully drain
        repeat (80) @(posedge rclk);

        // ---- overflow + beat count ----
        if (overflow !== 0) begin
            $display("FAIL: capture_cdc wfull asserted %0d time(s) - overflow", overflow);
            errors = errors + 1;
        end
        if (beat_count !== 10) begin
            $display("FAIL: beat_count=%0d, expected 10 (2 frames x 5 beats)", beat_count);
            errors = errors + 1;
        end

        // ---- framing: SOF on first beat of each frame, frame-valid held ----
        for (chk_b = 0; chk_b < beat_count; chk_b = chk_b + 1) begin
            if (chk_b == 0 || chk_b == 5) begin
                if (btuser[chk_b][0] !== 1'b1) begin
                    $display("FAIL: beat %0d expected SOF=1, got %b", chk_b, btuser[chk_b][0]);
                    errors = errors + 1;
                end
            end else if (btuser[chk_b][0] !== 1'b0) begin
                $display("FAIL: beat %0d unexpected SOF=1", chk_b);
                errors = errors + 1;
            end
            if (btuser[chk_b][3] !== 1'b1) begin
                $display("FAIL: beat %0d TUSER_O[3]=%b, expected 1 (frame valid)",
                         chk_b, btuser[chk_b][3]);
                errors = errors + 1;
            end
        end

        // ---- byte-exact packing check on frame 0 (beats 0..4 -> 40 bytes) ----
        for (chk_b = 0; chk_b < 5; chk_b = chk_b + 1)
            for (chk_k = 0; chk_k < 8; chk_k = chk_k + 1)
                rec_bytes[chk_b*8 + chk_k] = beats[chk_b][8*chk_k +: 8];

        for (chk_g = 0; chk_g < 8; chk_g = chk_g + 1) begin
            chk_P0 = fed_px[4*chk_g+0]; chk_P1 = fed_px[4*chk_g+1];
            chk_P2 = fed_px[4*chk_g+2]; chk_P3 = fed_px[4*chk_g+3];
            exp_bytes[5*chk_g+0] = chk_P0[9:2];
            exp_bytes[5*chk_g+1] = chk_P1[9:2];
            exp_bytes[5*chk_g+2] = chk_P2[9:2];
            exp_bytes[5*chk_g+3] = chk_P3[9:2];
            exp_bytes[5*chk_g+4] = {chk_P3[1:0], chk_P2[1:0], chk_P1[1:0], chk_P0[1:0]};
        end

        for (chk_b = 0; chk_b < 40; chk_b = chk_b + 1)
            if (rec_bytes[chk_b] !== exp_bytes[chk_b]) begin
                $display("FAIL: frame0 byte[%0d] rec=%02x exp=%02x",
                         chk_b, rec_bytes[chk_b], exp_bytes[chk_b]);
                errors = errors + 1;
            end

        if (errors == 0)
            $display("PASS capture_path: decoder(64b beat)->capture_cdc_raw10->capture_packer: %0d beats, per-frame SOF+frame-valid across CDC, frame0 bytes match, no overflow", beat_count);
        else
            $display("=== capture_path TB: %0d ERROR(S) ===", errors);
        $finish;
    end

    // watchdog
    initial begin
        #1_000_000;
        $display("FAIL: watchdog timeout");
        $finish;
    end

endmodule

`default_nettype wire
