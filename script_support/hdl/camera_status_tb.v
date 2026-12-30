// camera_status_tb.v — self-checking testbench for camera_status.v (Milestone 1).
// Run on the Xeon:
//   cd ~/fpga/polarfire-soc-discovery-kit-reference-design/script_support
//   iverilog -o /tmp/cam_status_sim hdl/camera_status.v hdl/camera_status_tb.v && /tmp/cam_status_sim
// BLINK_BITS is overridden to 8 so the heartbeat is observable in simulation
// (2^8 = 256-clock blink period); hardware uses the default 27.
`timescale 1ns/1ps
module camera_status_tb;

    reg  clk = 1'b0;
    reg  rst_n = 1'b0;
    reg  training_done = 1'b0;
    reg  frame_end = 1'b0;
    wire cam_en, led_link, led_frame, cam_link, frame_toggle;
    integer errors = 0;
    integer edges;
    reg prev;

    camera_status #(.BLINK_BITS(8)) dut (
        .clk(clk), .rst_n(rst_n), .training_done(training_done),
        .frame_end(frame_end), .cam_en(cam_en),
        .led_link(led_link), .led_frame(led_frame),
        .cam_link(cam_link), .frame_toggle(frame_toggle)
    );

    always #5 clk = ~clk;    // 100 MHz sim clock

    task tick; begin @(posedge clk); #1; end endtask

    initial begin
        // T1: reset state — cam_en constant-high, LEDs dark
        tick; tick;
        if (cam_en !== 1'b1)   begin errors = errors + 1; $display("FAIL T1: cam_en != 1 in reset"); end
        if (led_link !== 1'b0) begin errors = errors + 1; $display("FAIL T1: led_link != 0 in reset"); end
        if (led_frame !== 1'b0) begin errors = errors + 1; $display("FAIL T1: led_frame != 0 in reset"); end
        if (cam_link !== 1'b0)     begin errors = errors + 1; $display("FAIL T1: cam_link != 0 in reset"); end
        if (frame_toggle !== 1'b0) begin errors = errors + 1; $display("FAIL T1: frame_toggle != 0 in reset"); end

        // T2: training_done -> led_link sets after 2FF sync, then sticky
        rst_n = 1'b1;
        training_done = 1'b1;
        repeat (5) tick;
        if (led_link !== 1'b1) begin errors = errors + 1; $display("FAIL T2: led_link not set"); end
        training_done = 1'b0;
        repeat (5) tick;
        if (led_link !== 1'b1) begin errors = errors + 1; $display("FAIL T2: led_link not sticky"); end
        if (cam_link !== 1'b1) begin errors = errors + 1; $display("FAIL T2: cam_link not set/sticky"); end

        // T3: no frames seen -> led_frame stays dark
        repeat (2000) tick;
        if (led_frame !== 1'b0) begin errors = errors + 1; $display("FAIL T3: led_frame high with no frames"); end

        // T4: frame_end pulse -> heartbeat blinks (BLINK_BITS=8: 256-clk period)
        @(negedge clk) frame_end = 1'b1;
        tick;
        @(negedge clk) frame_end = 1'b0;
        edges = 0;
        prev = 1'b0;
        repeat (768) begin
            tick;
            if (led_frame === 1'b1 && prev === 1'b0) edges = edges + 1;
            prev = led_frame;
        end
        if (edges < 2) begin errors = errors + 1; $display("FAIL T4: no heartbeat edges (got %0d)", edges); end
        $display("T4: %0d heartbeat rising edges in 768 clocks", edges);

        // T4b: frame_toggle flips exactly once per frame_end pulse (mailbox CDC)
        begin : t4b
            reg expected;
            expected = ~frame_toggle;      // first pulse must flip it
            repeat (3) begin
                @(negedge clk) frame_end = 1'b1;
                tick;
                @(negedge clk) frame_end = 1'b0;
                repeat (4) tick;           // let the flop settle
                if (frame_toggle !== expected) begin
                    errors = errors + 1;
                    $display("FAIL T4b: frame_toggle did not flip per pulse");
                end
                expected = ~expected;
            end
            $display("T4b: frame_toggle flipped on all 3 pulses");
        end

        // T5: re-reset clears sticky state, cam_en stays high
        rst_n = 1'b0;
        tick; tick;
        if (led_link !== 1'b0) begin errors = errors + 1; $display("FAIL T5: led_link not cleared"); end
        if (led_frame !== 1'b0) begin errors = errors + 1; $display("FAIL T5: led_frame not cleared"); end
        if (cam_en !== 1'b1)   begin errors = errors + 1; $display("FAIL T5: cam_en dropped"); end
        if (frame_toggle !== 1'b0) begin errors = errors + 1; $display("FAIL T5: frame_toggle not cleared"); end

        if (errors == 0) $display("ALL TESTS PASSED (6/6)");
        else             $display("TESTS FAILED: %0d error(s)", errors);
        $finish;
    end

endmodule