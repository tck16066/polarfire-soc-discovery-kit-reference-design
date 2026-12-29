// =============================================================================
// camera_probe_tb.v — testbench for camera_probe.v
//
// Models an IMX477-like SCCB slave (ACKs address byte 0x34 = {0x1A, W}) and
// runs the probe through three scenarios via the +MODE plusarg:
//   MODE=0  gated camera: ACKs only while cam_en=1 -> expect hi=1 lo=0
//   MODE=1  ungated:      always ACKs              -> expect hi=1 lo=1
//   MODE=2  dead bus:     never ACKs               -> expect hi=0 lo=0
//
// Also verifies:
//   - the probe actually sends the correct address byte (addr_ok)
//   - the expected number of START..STOP frames complete (8 per run:
//     2 trials x ATTEMPTS=4)
//   - `restart_n` (active low) clears the latches and re-runs cleanly (frames -> 16)
//
// The DUT is instantiated with simulation-friendly parameters (fast tick,
// short warmup); the FSM logic is parameter-independent.
//
// Run:
//   iverilog -g2005 -o cam_probe_sim camera_probe.v camera_probe_tb.v
//   vvp cam_probe_sim +MODE=0   (and +MODE=1, +MODE=2)
// =============================================================================
`timescale 1ns/1ps

module camera_probe_tb;

    // 50 MHz clock
    reg clk = 1'b0;
    always #10 clk = ~clk;

    reg     rst_n   = 1'b0;
    reg     restart_n = 1'b1;  // kit pushbutton, idle high (active low)
    wire    cam_en;
    wire    scl;
    wire    sda;
    wire    led_hi;
    wire    led_lo;

    // Bus pull-ups (model external / camera-side pull-ups)
    pullup(scl);
    pullup(sda);

    // DUT — fast parameters for simulation
    camera_probe #(
        .SCL_HALF_CYCLES(10),
        .WARMUP_CYCLES(5000)
    ) u_dut (
        .clk(clk), .rst_n(rst_n), .restart_n(restart_n),
        .cam_en(cam_en), .scl(scl), .sda(sda),
        .led_ack_en_hi(led_hi), .led_ack_en_lo(led_lo)
    );

    // ------------------------------------------------------------------
    // SCCB slave model
    // ------------------------------------------------------------------
    reg [31:0] mode = 32'd0;

    wire slave_enabled = (mode == 32'd1) ? 1'b1 :     // always ACK
                         (mode == 32'd0) ? cam_en :   // gated by cam_en
                                          1'b0;       // dead bus

    reg [7:0] rx       = 8'd0;
    reg [3:0] bcnt     = 4'd0;
    reg       in_frame = 1'b0;
    reg       slave_oe = 1'b0;  // 1 = pull SDA low (ACK)
    reg       addr_ok  = 1'b0;  // correct address byte observed
    reg [7:0] frames   = 8'd0;  // completed START..STOP frames
    reg       scl_d    = 1'b1;
    reg       sda_d    = 1'b1;

    // Slave open-drain driver on SDA (wired-AND with the DUT's driver)
    assign sda = slave_oe ? 1'b0 : 1'bz;

    always @(posedge clk) begin
        scl_d <= scl;
        sda_d <= sda;
        if (!restart_n) begin
            // Resync the slave model when the probe restarts
            in_frame <= 1'b0;
            slave_oe <= 1'b0;
            bcnt     <= 4'd0;
            rx       <= 8'd0;
        end else if (rst_n) begin
            // START: SDA falls while SCL high
            if (!in_frame && sda_d && !sda && scl) begin
                in_frame <= 1'b1;
                bcnt     <= 4'd0;
                rx       <= 8'd0;
            end
            // STOP: SDA rises while SCL high
            if (in_frame && !sda_d && sda && scl) begin
                in_frame <= 1'b0;
                frames   <= frames + 8'd1;
            end
            // Data sampling on SCL rising edge
            if (in_frame && !scl_d && scl) begin
                if (bcnt < 4'd8) begin
                    rx   <= {rx[6:0], sda};
                    bcnt <= bcnt + 4'd1;
                end else if (bcnt == 4'd8) begin
                    // 9th edge only: ACK slot. bcnt=9 marks "past ACK" so the
                    // STOP-phase SCL rise (10th edge) does NOT re-drive SDA —
                    // a real slave has released the bus by then.
                    if (rx == 8'h34) addr_ok <= 1'b1;
                    if (rx == 8'h34 && slave_enabled) slave_oe <= 1'b1;
                    bcnt <= 4'd9;
                end
            end
            // Release ACK after SCL falls
            if (in_frame && scl_d && !scl) slave_oe <= 1'b0;
        end
    end

    // ------------------------------------------------------------------
    // Stimulus + self-check
    // ------------------------------------------------------------------
    reg [31:0] exp_hi = 0;
    reg [31:0] exp_lo = 0;
    integer errors = 0;

    task check_run(input [31:0] run_id);
        begin
            if (led_hi !== exp_hi[0] || led_lo !== exp_lo[0]) begin
                $display("FAIL run %0d: LEDs hi=%b lo=%b (expected hi=%b lo=%b)",
                         run_id, led_hi, led_lo, exp_hi, exp_lo);
                errors = errors + 1;
            end
            if (!addr_ok) begin
                $display("FAIL run %0d: probe never sent address byte 0x34", run_id);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        if (!$value$plusargs("MODE=%d", mode)) mode = 32'd0;
        case (mode)
            32'd0:    begin exp_hi = 32'd1; exp_lo = 32'd0; end // gated camera
            32'd1:    begin exp_hi = 32'd1; exp_lo = 32'd1; end // always ACK
            default:  begin exp_hi = 32'd0; exp_lo = 32'd0; end // dead bus
        endcase

        rst_n = 1'b0;
        #200;
        rst_n = 1'b1;

        // Run 1: warm(100us) + probe + warm + probe + gaps; 2 ms is ample.
        #2_000_000;
        check_run(1);
        if (frames !== 8'd8) begin
            $display("FAIL run 1: frames=%0d (expected 8)", frames);
            errors = errors + 1;
        end

        // Restart: active-low pulse clears latches, re-run.
        restart_n = 1'b0;
        #2000;              // hold 2 us
        restart_n = 1'b1;
        #2_000_000;
        check_run(2);
        if (frames !== 8'd16) begin
            $display("FAIL run 2: frames=%0d (expected 16)", frames);
            errors = errors + 1;
        end

        if (errors == 0)
            $display("PASS MODE=%0d (hi=%b lo=%b addr_ok=%b frames=%0d)",
                     mode, led_hi, led_lo, addr_ok, frames);
        else
            $display("FAIL MODE=%0d: %0d errors", mode, errors);
        $finish;
    end

endmodule