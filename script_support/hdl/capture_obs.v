// ============================================================================
// capture_obs.v — M3 diagnostic: per-frame geometry of the decoder stream.
//
// In the pixel-clock domain (wclk) this module counts, between consecutive
// decoder SOF pulses (TUSER_O[0] rising edges, which occur in blanking):
//   beat_cnt : wclk cycles with TVALID_O high   (pixels delivered per frame)
//   line_cnt : wclk cycles with TLAST_O  high   (lines delivered per frame)
// Both are latched at each SOF rising edge and the counters restart, so each
// latch holds one complete SOF-to-SOF interval.  The two latched values are
// published alternately on the 24-bit OBS field {WORD_COUNT_OBS[15:0],
// DATA_TYPE_OBS[7:0]} (see counter_axi_slave mbx0 bits [30:7]):
//   even intervals -> beats  (value ~5,000,000, fits 24 bits)
//   odd  intervals -> lines  (value ~1944)
// The magnitude tells you which one you read (lines < 65536).
//
// Purpose: the 2027-01-01 capture test worked but ERROR_COUNT still climbs
// (~1.7-3.7 M/s) and only ~6-16 of the 16.5 frames/s commit.  This answers
// whether a decoder frame really carries 2592*1944 = 5,038,848 pixel beats
// (and 1944 lines) or not — the number the packer's PIXELS_PER_FRAME relies on.
// Pure Verilog-2001.
// ============================================================================
`default_nettype none

module capture_obs (
    input  wire        wclk,
    input  wire        wrst_n,
    input  wire [3:0]  tuser,
    input  wire        tvalid,
    input  wire        tlast,
    output wire [15:0] obs_hi,     // value[23:8]  -> WORD_COUNT_OBS[15:0]
    output wire [7:0]  obs_lo      // value[7:0]   -> DATA_TYPE_OBS[7:0]
);

    reg        sof_d;
    reg [31:0] beat_cnt;
    reg [31:0] line_cnt;
    reg [23:0] latched_beats;
    reg [15:0] latched_lines;
    reg        phase;              // 0 = publish beats, 1 = publish lines

    wire sof_rise = tuser[0] & ~sof_d;

    always @(posedge wclk or negedge wrst_n) begin
        if (!wrst_n) begin
            sof_d         <= 1'b0;
            beat_cnt      <= 32'd0;
            line_cnt      <= 32'd0;
            latched_beats <= 24'd0;
            latched_lines <= 16'd0;
            phase         <= 1'b0;
        end else begin
            sof_d <= tuser[0];
            if (sof_rise) begin
                latched_beats <= beat_cnt[23:0];
                latched_lines <= line_cnt[15:0];
                beat_cnt      <= 32'd0;
                line_cnt      <= 32'd0;
                phase         <= ~phase;
            end else begin
                if (tvalid) beat_cnt <= beat_cnt + 1'b1;
                if (tlast)  line_cnt <= line_cnt + 1'b1;
            end
        end
    end

    wire [23:0] obs_val = phase ? {8'd0, latched_lines} : latched_beats;

    assign obs_hi = obs_val[23:8];
    assign obs_lo = obs_val[7:0];

endmodule

`default_nettype wire
