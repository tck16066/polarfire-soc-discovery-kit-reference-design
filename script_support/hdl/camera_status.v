// ============================================================================
// camera_status.v — Milestone 1 first-light observation block (MIPI CSI-2 RX)
//
// Three board-visible outputs from the camera chain, all clocked by
// PARALLEL_CLK (the decoder's pixel clock, PLL-multiplied from the camera's
// own recovered lane clock). Because the clock dies with the camera, the
// outputs do too — which is correct: no camera => no LEDs.
//
//   cam_en    — constant 1'b1. J11 pin 11 (ball Y14) camera enable. M0 proved
//               the sensor ACKs SCCB with this held high at configuration
//               time; nothing in the fabric needs to change it, so it is
//               hard-tied here rather than routed to a register bit.
//   led_link  — LED3 (U20). Sticky "lane training done" indicator: set from
//               the DFN1_2-synchronized training_done (RX_CLK_G domain,
//               quasi-static) via a 2FF sync into this domain, then latched.
//               Solid = IOD/training chain came up. Dark = it never did
//               (wrong P/N, no sensor stream, or training failure).
//   led_frame — LED4 (U21). ~1 Hz heartbeat, gated by "at least one FRAME_END
//               ever seen" (sticky). Blinking = frames flowing through the
//               decoder. Dark = decoder never saw a frame end.
//
// Mailbox observation (M1, 2026-12-29): the operator cannot see the LEDs, so
// cam_link and frame_toggle expose the same state to the counter slave's
// hardware-driven MBX0/MBX1 (read via the existing sysfs mailbox attributes):
//   cam_link     — sticky training-done (fan-out of led_link).
//   frame_toggle — toggles once per FRAME_END; the counter slave 2FF-syncs it
//                  and edge-detects in the FABCLK domain to count frames
//                  (toggle CDC: robust at any frame rate, no missed pulses).
//
// BLINK_BITS: heartbeat rate = f_clk / 2^BLINK_BITS (MSB of a free-running
// counter, 50% duty). Default 27 @ ~112.5 MHz => ~1.2 Hz. The testbench
// overrides to 8 for observability.
// ============================================================================
module camera_status #(
    parameter BLINK_BITS = 27
) (
    input  wire clk,            // PARALLEL_CLK (decoder pixel-clock domain)
    input  wire rst_n,          // PARALLEL_CLK_RESET_N (post-training release)
    input  wire training_done,  // synchronized training_done (quasi-static)
    input  wire frame_end,      // decoder FRAME_END_O pulse (this domain)
    output wire cam_en,         // J11-11 (Y14), hard-tied high
    output wire led_link,       // LED3 (U20)
    output wire led_frame,      // LED4 (U21)
    output wire cam_link,       // mailbox obs: sticky link (fan-out of led_link)
    output wire frame_toggle    // mailbox obs: toggles per FRAME_END (pixel domain)
);

    // ------------------------------------------------------------------
    // cam_en: constant — no register, no software (M0 decision).
    // ------------------------------------------------------------------
    assign cam_en = 1'b1;

    // ------------------------------------------------------------------
    // led_link: 2FF sync (training_done is quasi-static) + sticky latch.
    // ------------------------------------------------------------------
    reg td_meta, td_sync;
    reg link_up;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            td_meta <= 1'b0;
            td_sync <= 1'b0;
            link_up <= 1'b0;
        end else begin
            td_meta <= training_done;
            td_sync <= td_meta;
            if (td_sync)
                link_up <= 1'b1;       // sticky: once trained, stays lit
        end
    end

    assign led_link = link_up;
    assign cam_link = link_up;    // mailbox observation fan-out (same sticky state)

    // frame_toggle: one toggle per FRAME_END pulse (pixel domain) — CDC source
    // for the counter slave's frame counter (toggle encoding is robust at any
    // frame rate: every pulse produces exactly one destination-domain edge).
    reg frame_toggle_r;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)         frame_toggle_r <= 1'b0;
        else if (frame_end) frame_toggle_r <= ~frame_toggle_r;
    end
    assign frame_toggle = frame_toggle_r;

    // ------------------------------------------------------------------
    // led_frame: sticky frame_seen + free-running blink counter.
    // ------------------------------------------------------------------
    reg                   frame_seen;
    reg [BLINK_BITS-1:0]  blink_cnt;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            frame_seen <= 1'b0;
            blink_cnt  <= {BLINK_BITS{1'b0}};
        end else begin
            if (frame_end)
                frame_seen <= 1'b1;    // sticky: any frame ever seen
            blink_cnt <= blink_cnt + 1'b1;
        end
    end

    assign led_frame = frame_seen & blink_cnt[BLINK_BITS-1];

endmodule