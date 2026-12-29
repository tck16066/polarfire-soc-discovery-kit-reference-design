// =============================================================================
// camera_probe.v — SCCB ACK probe for the RPi HQ camera (IMX477) on J11.
//
// Minimal bring-up aid: no MIPI decoder IP, no Linux dependency. Replaces the
// "multimeter on J11 pin 15" step of the build spec with a functional test —
// asks the camera directly whether it is powered and its SCCB interface alive.
//
// Sequence (auto-runs once at configuration; `restart_n` input re-runs it):
//   1. CAM_EN = 1, wait WARMUP (~100 ms) for camera power to settle.
//   2. Bit-bang SCCB (I2C-compatible): START + {0x1A, W} + ACK slot, ATTEMPTS
//      times; any ACK latches led_ack_en_hi.
//   3. CAM_EN = 0, repeat the trial; any ACK latches led_ack_en_lo.
//
// LED interpretation:
//   hi only   -> CAM_EN gates camera power (pin 15 is a switched rail)
//   both      -> CAM_EN does not gate power; camera powered regardless
//   neither   -> no power, or bad SCCB physical layer (pull-ups / wiring /
//                inferred pin mapping) — spec risk items 1, 4, 5
//
// IO notes:
//   cam_en J11 pin 11 = Y14; scl J11 pin 13 = T21 (open-drain, PDC internal
//   pull-up); sda J11 pin 14 = T20 (open-drain, PDC internal pull-up);
//   restart_n     U18 = kit Switch 2, ACTIVE LOW (PDC pull-up; shared with EXT_RST_N)
//   led_ack_en_hi U20 = LED3        (kit UG Table 3-1; repurposed from GPIO demo)
//   led_ack_en_lo U21 = LED4        (kit UG Table 3-1; repurposed from GPIO demo)
//   Caveat: pin<->ball verified vs kit UG Table 7-5, but signal<->ball for
//   J11 control pins is INFERRED from silkscreen (confirm vs schematic).
//   Bank 0 HSIO = fixed 1.8 V -> LVCMOS18.
//   All registers carry power-on initializers; rst_n may be tied high if the
//   design has no reset source.
//   v1 probes the single documented address (0x1A); an address sweep is the
//   fallback if that address proves wrong (spec section 8).
// =============================================================================

module camera_probe #(
    parameter integer CLK_FREQ_HZ     = 50_000_000, // kit oscillator (ball per PDC)
    parameter integer SCL_HALF_CYCLES = 250,        // ~100 kHz SCL at 50 MHz
    parameter integer WARMUP_CYCLES   = 5_000_000,  // ~100 ms power-settle wait
    parameter integer ATTEMPTS        = 4,          // ACK attempts per trial
    parameter [6:0]   SLAVE_ADDR      = 7'h1A       // IMX477 SCCB address (unverified)
) (
    input  wire clk,       // 50 MHz fabric clock
    input  wire rst_n,     // active-low reset; tie high if unused
    input  wire restart_n, // kit pushbutton, ACTIVE LOW (PDC internal pull-up):
                           // abort, clear latches, re-run

    output wire cam_en,    // J11 pin 11 (inferred ball Y14)

    inout  wire scl,       // J11 pin 13 (inferred ball T21)
    inout  wire sda,       // J11 pin 14 (inferred ball T20)

    output wire led_ack_en_hi, // indicator: ACK seen during CAM_EN = 1 trial
    output wire led_ack_en_lo  // indicator: ACK seen during CAM_EN = 0 trial
);

    // ------------------------------------------------------------------
    // Control pulse: top-level FSM -> probe engine (one-cycle, registered).
    // ------------------------------------------------------------------
    reg probe_start = 1'b0;

    // ------------------------------------------------------------------
    // Open-drain pads: drive 0, else release (pull-ups return the line high).
    // ------------------------------------------------------------------
    reg scl_oe = 1'b0; // 1 = drive low
    reg sda_oe = 1'b0;
    assign scl = scl_oe ? 1'b0 : 1'bz;
    assign sda = sda_oe ? 1'b0 : 1'bz;
    wire sda_bus = sda; // pad readback for ACK sampling

    // ------------------------------------------------------------------
    // Slow tick: one pulse per SCL half-period.
    // ------------------------------------------------------------------
    reg [15:0] div_cnt = 16'd0;
    wire tick = (div_cnt == SCL_HALF_CYCLES);
    always @(posedge clk) begin
        if (!rst_n)    div_cnt <= 16'd0;
        else if (tick) div_cnt <= 16'd0;
        else           div_cnt <= div_cnt + 1'b1;
    end

    // ------------------------------------------------------------------
    // SCCB probe engine.
    // Per attempt: START + {addr,W} + ACK slot + STOP. ack_seen is sticky
    // across ATTEMPTS; `done` pulses one cycle when the run completes.
    // SCL high/low each last one tick (~5 us at 50 MHz / 250): deliberately
    // slow for an uncharacterized bus.
    // ------------------------------------------------------------------
    localparam [3:0] P_IDLE    = 4'd0,
                     P_START   = 4'd1,  // SDA falls while SCL released (START)
                     P_SCL_LO  = 4'd2,  // pull SCL low
                     P_BIT_SET = 4'd3,  // present bit on SDA (SCL low)
                     P_BIT_HI  = 4'd4,  // SCL high
                     P_BIT_LO  = 4'd5,  // SCL low, next bit / go to ACK
                     P_ACK_REL = 4'd6,  // release SDA for slave ACK
                     P_ACK_HI  = 4'd7,  // SCL high (slave drives ACK)
                     P_ACK_SMP = 4'd8,  // sample SDA one tick after SCL rise
                     P_ACK_LO  = 4'd9,  // SCL low, fold ACK into sticky bit
                     P_STOP_A  = 4'd10, // SDA low (SCL low)
                     P_STOP_B  = 4'd11, // SCL high
                     P_STOP_C  = 4'd12, // release SDA (rising edge = STOP)
                     P_GAP     = 4'd13; // pause between attempts

    reg [3:0]  p_state  = P_IDLE;
    reg [2:0]  bit_idx  = 3'd7;   // counts 7 -> 0 (MSB first)
    reg [7:0]  attempt  = 8'd0;
    reg [15:0] gap_cnt  = 16'd0;
    reg        ack_r    = 1'b0;   // ACK of the current attempt
    reg        ack_seen = 1'b0;   // sticky OR across attempts
    reg        busy     = 1'b0;
    reg        done     = 1'b0;

    wire [7:0] addr_byte = {SLAVE_ADDR, 1'b0}; // write transfer

    always @(posedge clk) begin
        if (!rst_n) begin
            p_state <= P_IDLE; bit_idx <= 3'd7; attempt <= 8'd0;
            gap_cnt <= 16'd0;  ack_r <= 1'b0;   ack_seen <= 1'b0;
            busy <= 1'b0;      done <= 1'b0;
            scl_oe <= 1'b0;    sda_oe <= 1'b0;
        end else if (!restart_n) begin
            // Abort any in-flight probe, release the bus.
            p_state <= P_IDLE; busy <= 1'b0; done <= 1'b0;
            scl_oe <= 1'b0;    sda_oe <= 1'b0;
        end else begin
            done <= 1'b0;
            if (probe_start) begin
                p_state <= P_START; bit_idx <= 3'd7; attempt <= 8'd0;
                gap_cnt <= 16'd0;   ack_r <= 1'b0;   ack_seen <= 1'b0;
                busy <= 1'b1;
                scl_oe <= 1'b0;     sda_oe <= 1'b0;  // bus idle
            end else if (busy && tick) begin
                case (p_state)
                P_START: begin
                    sda_oe <= 1'b1;
                    p_state <= P_SCL_LO;
                end
                P_SCL_LO: begin
                    scl_oe <= 1'b1;
                    p_state <= P_BIT_SET;
                end
                P_BIT_SET: begin
                    // '0' bit: drive low. '1' bit: release (pull-up takes it high).
                    sda_oe <= (addr_byte[bit_idx] == 1'b0);
                    p_state <= P_BIT_HI;
                end
                P_BIT_HI: begin
                    scl_oe <= 1'b0;
                    p_state <= P_BIT_LO;
                end
                P_BIT_LO: begin
                    scl_oe <= 1'b1;
                    if (bit_idx == 3'd0) p_state <= P_ACK_REL;
                    else begin
                        bit_idx <= bit_idx - 3'd1;
                        p_state <= P_BIT_SET;
                    end
                end
                P_ACK_REL: begin
                    sda_oe <= 1'b0;
                    p_state <= P_ACK_HI;
                end
                P_ACK_HI: begin
                    scl_oe <= 1'b0;
                    p_state <= P_ACK_SMP;
                end
                P_ACK_SMP: begin
                    ack_r <= (sda_bus == 1'b0); // slave pulls SDA low to ACK
                    p_state <= P_ACK_LO;
                end
                P_ACK_LO: begin
                    scl_oe   <= 1'b1;
                    ack_seen <= ack_seen | ack_r;
                    p_state  <= P_STOP_A;
                end
                P_STOP_A: begin
                    sda_oe <= 1'b1;
                    p_state <= P_STOP_B;
                end
                P_STOP_B: begin
                    scl_oe <= 1'b0;
                    p_state <= P_STOP_C;
                end
                P_STOP_C: begin
                    sda_oe <= 1'b0; // STOP: SDA rises while SCL high
                    if (attempt == ATTEMPTS - 1) begin
                        busy <= 1'b0;
                        done <= 1'b1;
                        p_state <= P_IDLE;
                    end else begin
                        attempt <= attempt + 8'd1;
                        gap_cnt <= 16'd0;
                        p_state <= P_GAP;
                    end
                end
                P_GAP: begin
                    // ~1 ms pause between attempts at the default tick rate.
                    if (gap_cnt == 16'd199) p_state <= P_START;
                    else                    gap_cnt <= gap_cnt + 1'b1;
                end
                default: p_state <= P_IDLE;
                endcase
            end
        end
    end

    // ------------------------------------------------------------------
    // Top-level sequencer:
    //   warm (EN=1) -> probe -> warm (EN=0) -> probe -> done (latched).
    // `restart_n` clears both latches and re-runs from the start.
    // ------------------------------------------------------------------
    localparam [2:0] T_WARM_HI = 3'd0, T_PROBE_HI = 3'd1,
                     T_WARM_LO = 3'd2, T_PROBE_LO = 3'd3, T_DONE    = 3'd4;

    reg [2:0]  t_state  = T_WARM_HI;
    reg [23:0] warm_cnt = 24'd0;  // WARMUP_CYCLES (5e6) fits in 24 bits
    reg        cam_en_r = 1'b1;
    reg        ack_hi_r = 1'b0;
    reg        ack_lo_r = 1'b0;

    always @(posedge clk) begin
        if (!rst_n) begin
            t_state <= T_WARM_HI; warm_cnt <= 24'd0; cam_en_r <= 1'b1;
            ack_hi_r <= 1'b0; ack_lo_r <= 1'b0; probe_start <= 1'b0;
        end else begin
            probe_start <= 1'b0;
            if (!restart_n) begin
                t_state <= T_WARM_HI; warm_cnt <= 24'd0; cam_en_r <= 1'b1;
                ack_hi_r <= 1'b0; ack_lo_r <= 1'b0;
            end else begin
                case (t_state)
                T_WARM_HI: begin
                    cam_en_r <= 1'b1;
                    if (warm_cnt == WARMUP_CYCLES) begin
                        warm_cnt <= 24'd0;
                        probe_start <= 1'b1;
                        t_state <= T_PROBE_HI;
                    end else begin
                        warm_cnt <= warm_cnt + 1'b1;
                    end
                end
                T_PROBE_HI: begin
                    if (done) begin
                        ack_hi_r <= ack_hi_r | ack_seen;
                        warm_cnt <= 24'd0;
                        t_state <= T_WARM_LO;
                    end
                end
                T_WARM_LO: begin
                    cam_en_r <= 1'b0;
                    if (warm_cnt == WARMUP_CYCLES) begin
                        warm_cnt <= 24'd0;
                        probe_start <= 1'b1;
                        t_state <= T_PROBE_LO;
                    end else begin
                        warm_cnt <= warm_cnt + 1'b1;
                    end
                end
                T_PROBE_LO: begin
                    if (done) begin
                        ack_lo_r <= ack_lo_r | ack_seen;
                        t_state <= T_DONE;
                    end
                end
                T_DONE: ; // hold result; restart_n re-runs
                default: t_state <= T_WARM_HI;
                endcase
            end
        end
    end

    assign cam_en        = cam_en_r;
    assign led_ack_en_hi = ack_hi_r;
    assign led_ack_en_lo = ack_lo_r;

endmodule