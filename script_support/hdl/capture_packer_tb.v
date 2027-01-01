`timescale 1ns/1ps
`default_nettype none

// capture_packer_tb.v
//
// Self-checking testbench for capture_packer.v.  Three phases:
//   1) packing  - feed a 32-pixel pattern (8 MIPI groups = 40 bytes = 5 beats),
//                 reconstruct the 40-byte stream from the captured beats and
//                 compare byte-for-byte against the expected MIPI RAW10 packing.
//   2) framing  - feed one 32-pixel frame with SOF on the first pixel; check the
//                 SOF tags exactly the first beat, frame-valid is held on all
//                 beats, and falls cleanly once the frame has drained.
//   3) scale    - feed one OV5647 line (2592 px = 3240 B) and check exactly 405
//                 whole beats come out (no partial tail, no loss).
// The DUT is built with PIXELS_PER_FRAME=32 so a "frame" completes in sim.

module capture_packer_tb;

    localparam integer PIX_W   = 10;
    localparam integer PPF     = 32;          // small frame for fast framing test
    localparam integer FIFO_D  = 32;

    reg clk = 1'b0;
    reg rst_n;
    reg [PIX_W-1:0] TDATA_I = {PIX_W{1'b0}};
    reg             TVALID_I = 1'b0;
    reg [15:0]      TUSER_I  = 16'd0;

    wire [PIX_W-1:0] _;
    wire [63:0] TDATA_O;
    wire [7:0]  TKEEP_O;
    wire        TLAST_O;
    wire [15:0] TUSER_O;
    wire        TVALID_O;

    capture_packer #(
        .PIX_W            (PIX_W),
        .BYTE_FIFO_DEPTH  (FIFO_D),
        .PIXELS_PER_FRAME (PPF)
    ) dut (
        .clk      (clk),
        .rst_n    (rst_n),
        .TDATA_I  (TDATA_I),
        .TVALID_I (TVALID_I),
        .TUSER_I  (TUSER_I),
        .TDATA_O  (TDATA_O),
        .TKEEP_O  (TKEEP_O),
        .TLAST_O  (TLAST_O),
        .TUSER_O  (TUSER_O),
        .TVALID_O (TVALID_O)
    );

    always #5 clk = ~clk;   // 100 MHz

    // ---- beat collector (blocking assigns are fine for a TB monitor) ----
    integer beat_count = 0;
    reg [63:0] beats  [0:2047];
    reg [15:0] btuser [0:2047];
    always @(posedge clk) begin
        if (TVALID_O === 1'b1 && beat_count < 2048) begin
            beats[beat_count]  = TDATA_O;
            btuser[beat_count] = TUSER_O;
            beat_count         = beat_count + 1;
        end
    end

    integer errors = 0;

    // ---- protocol monitor: SOF (TUSER_O[0]) must never be high without TVALID_O ----
    // frame_writer BOUNDARY_MODE=2 samples TUSER_I[0] EVERY clock (not gated by
    // TVALID).  A held SOF tag starts a frame on a non-valid cycle, and the next
    // cycle's boundary_sof fires busy_protocol_event (seen on hardware 2026-12-31:
    // SOF tag lingered between emitted beats, no frame ever committed).
    always @(posedge clk) begin
        if (rst_n === 1'b1 && TUSER_O[0] === 1'b1 && TVALID_O !== 1'b1) begin
            $display("FAIL protocol: TUSER_O[0] (SOF) high with TVALID_O=%b at %0t", TVALID_O, $time);
            errors = errors + 1;
        end
    end

    task do_reset;
        begin
            @(negedge clk);
            TVALID_I = 1'b0; TUSER_I = 16'd0; TDATA_I = {PIX_W{1'b0}};
            rst_n = 1'b0;
            beat_count = 0;
            repeat (4) @(posedge clk);
            @(negedge clk);
            rst_n = 1'b1;
            @(posedge clk);
            #1;                       // settle: avoid driving at the sampling edge
        end
    endtask

    task send_pixel(input [PIX_W-1:0] px, input sof);
        begin
            TDATA_I  = px;
            TVALID_I = 1'b1;
            TUSER_I  = {15'd0, sof};
            @(posedge clk);
            #1;
        end
    endtask

    // ---------------- Phase 1: MIPI packing correctness ----------------
    task phase1_packing;
        integer i, b, k, g;
        integer P0, P1, P2, P3;
        reg [9:0] px [0:31];
        reg [7:0] exp_bytes [0:39];
        reg [7:0] rec_bytes [0:39];
        begin
            do_reset;
            for (i = 0; i < 32; i = i + 1) begin
                px[i] = (i*251 + 37) & 10'h3FF;
                send_pixel(px[i], 1'b0);
            end
            TVALID_I = 1'b0; TUSER_I = 16'd0;
            repeat (40) @(posedge clk);          // let the FIFO drain

            if (beat_count !== 5) begin
                $display("FAIL phase1: beat_count=%0d, expected 5", beat_count);
                errors = errors + 1;
            end
            if (TKEEP_O !== 8'hFF) begin
                $display("FAIL phase1: TKEEP_O=%b, expected 8'hFF", TKEEP_O);
                errors = errors + 1;
            end

            // reconstruct the 40-byte stream (little-endian per beat)
            for (b = 0; b < 5; b = b + 1)
                for (k = 0; k < 8; k = k + 1)
                    rec_bytes[b*8 + k] = beats[b][8*k +: 8];

            // expected MIPI RAW10 bytes
            for (g = 0; g < 8; g = g + 1) begin
                P0 = px[4*g+0]; P1 = px[4*g+1]; P2 = px[4*g+2]; P3 = px[4*g+3];
                exp_bytes[5*g+0] = P0[9:2];
                exp_bytes[5*g+1] = P1[9:2];
                exp_bytes[5*g+2] = P2[9:2];
                exp_bytes[5*g+3] = P3[9:2];
                exp_bytes[5*g+4] = {P3[1:0], P2[1:0], P1[1:0], P0[1:0]};
            end

            for (b = 0; b < 40; b = b + 1)
                if (rec_bytes[b] !== exp_bytes[b]) begin
                    $display("FAIL phase1: byte[%0d] rec=%02x exp=%02x",
                             b, rec_bytes[b], exp_bytes[b]);
                    errors = errors + 1;
                end

            // independent unpack check: recover pixels from rec_bytes
            for (g = 0; g < 8; g = g + 1) begin
                if ({rec_bytes[5*g+0][7:0], rec_bytes[5*g+4][1:0]} !==
                    {px[4*g+0][9:2], px[4*g+0][1:0]}) begin
                    $display("FAIL phase1: unpack pixel %0d mismatch", 4*g+0);
                    errors = errors + 1;
                end
            end
            if (errors == 0)
                $display("PASS phase1: 32 px -> 5 beats, 40 bytes match MIPI RAW10 packing");
        end
    endtask

    // ---------------- Phase 2: framing (SOF + held frame-valid) ----------------
    task phase2_framing;
        integer i, b;
        reg [9:0] px;
        begin
            do_reset;
            for (i = 0; i < PPF; i = i + 1) begin
                px = (i*97 + 11) & 10'h3FF;
                send_pixel(px, (i == 0));       // SOF on the first pixel
            end
            TVALID_I = 1'b0; TUSER_I = 16'd0;
            repeat (40) @(posedge clk);

            if (beat_count !== 5) begin
                $display("FAIL phase2: beat_count=%0d, expected 5", beat_count);
                errors = errors + 1;
            end
            // SOF tags the first beat only
            if (btuser[0][0] !== 1'b1) begin
                $display("FAIL phase2: first beat TUSER_O[0]=%b, expected 1 (SOF)",
                         btuser[0][0]);
                errors = errors + 1;
            end
            for (b = 1; b < beat_count; b = b + 1)
                if (btuser[b][0] !== 1'b0) begin
                    $display("FAIL phase2: beat %0d TUSER_O[0]=%b, expected 0", b, btuser[b][0]);
                    errors = errors + 1;
                end
            // frame-valid held on every beat of the frame
            for (b = 0; b < beat_count; b = b + 1)
                if (btuser[b][3] !== 1'b1) begin
                    $display("FAIL phase2: beat %0d TUSER_O[3]=%b, expected 1 (frame valid)",
                             b, btuser[b][3]);
                    errors = errors + 1;
                end
            // and it must have fallen once the frame drained (clean EOF edge)
            if (TUSER_O[3] !== 1'b0) begin
                $display("FAIL phase2: TUSER_O[3]=%b after drain, expected 0 (EOF fell)",
                         TUSER_O[3]);
                errors = errors + 1;
            end
            if (errors == 0)
                $display("PASS phase2: SOF on first beat, frame-valid held + clean fall");
        end
    endtask

    // ---------------- Phase 3: one full line -> 405 whole beats ----------------
    task phase3_line;
        integer i;
        reg [9:0] px;
        begin
            do_reset;
            for (i = 0; i < 2592; i = i + 1) begin
                px = (i*131 + 7) & 10'h3FF;
                send_pixel(px, (i == 0));
            end
            TVALID_I = 1'b0; TUSER_I = 16'd0;
            repeat (60) @(posedge clk);

            if (beat_count !== 405) begin
                $display("FAIL phase3: beat_count=%0d, expected 405 (2592 px = 3240 B)",
                         beat_count);
                errors = errors + 1;
            end else begin
                $display("PASS phase3: 2592 px line -> %0d whole beats (3240 bytes, no tail)",
                         beat_count);
            end
        end
    endtask

    // ---------------- Phase 4: multi-frame framing ----------------
    // Regression cover for the frame_valid one-shot fix: frame_done lingers high
    // until the next SOF, so a drained FIFO must not re-fire the frame-valid fall
    // over the next frame's SOF rise.  The combined capture_path TB caught this;
    // this phase covers it at the packer unit level (no CDC).
    task phase4_multiframe;
        integer i, b;
        reg [9:0] px;
        begin
            do_reset;
            for (i = 0; i < PPF; i = i + 1) begin
                px = (i*97 + 11) & 10'h3FF;
                send_pixel(px, (i == 0));
            end
            TVALID_I = 1'b0; TUSER_I = 16'd0;
            repeat (12) @(posedge clk);          // blanking gap
            for (i = 0; i < PPF; i = i + 1) begin
                px = (i*53 + 29) & 10'h3FF;
                send_pixel(px, (i == 0));
            end
            TVALID_I = 1'b0; TUSER_I = 16'd0;
            repeat (40) @(posedge clk);

            if (beat_count !== 10) begin
                $display("FAIL phase4: beat_count=%0d, expected 10", beat_count);
                errors = errors + 1;
            end
            if (beat_count >= 6 && (btuser[0][0] !== 1'b1 || btuser[5][0] !== 1'b1)) begin
                $display("FAIL phase4: SOF missing on frame-first beats (b0=%b b5=%b)",
                         btuser[0][0], btuser[5][0]);
                errors = errors + 1;
            end
            for (b = 0; b < beat_count; b = b + 1)
                if (btuser[b][3] !== 1'b1) begin
                    $display("FAIL phase4: beat %0d TUSER_O[3]=%b, expected 1 (frame valid)",
                             b, btuser[b][3]);
                    errors = errors + 1;
                end
            if (errors == 0)
                $display("PASS phase4: 2 frames -> SOF on each frame-first beat, frame-valid held across both");
        end
    endtask

    // ---------------- watchdog + summary ----------------
    initial begin
        #2_000_000;
        $display("FAIL: watchdog timeout");
        $finish;
    end

    initial begin
        rst_n = 1'b0;
        phase1_packing;
        phase2_framing;
        phase3_line;
        phase4_multiframe;
        if (errors == 0)
            $display("=== capture_packer TB: ALL PHASES PASSED ===");
        else begin
            $display("=== capture_packer TB: %0d ERROR(S) ===", errors);
            $finish;
            $stop;
        end
        $finish;
    end

endmodule

`default_nettype wire