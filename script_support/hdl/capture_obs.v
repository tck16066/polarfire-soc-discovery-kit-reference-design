// ============================================================================
// capture_obs.v — M3 diagnostic counters for the decoder AXI4-Stream sideband.
//
// Counts, in the pixel-clock domain (wclk):
//   sof_any_cnt[15:0] : wclk cycles where decoder TUSER_O[0] is high (any,
//                       whether TVALID_O is high or not)
//   sof_val_cnt[7:0]  : wclk cycles where TUSER_O[0] is high AND TVALID_O high
//
// Wired to DATA_TYPE_OBS / WORD_COUNT_OBS -> counter_axi_slave data_type_i /
// word_count_i -> mbx0 bits[14:7] / bits[30:15].  The board can then tell
// whether the decoder pulses TUSER[0] at all (the 2026-12-31 capture test could
// not explain an absent SOF without this), and whether it coincides with TVALID.
// Pure Verilog-2001.
// ============================================================================
`default_nettype none

module capture_obs (
    input  wire        wclk,
    input  wire        wrst_n,
    input  wire [3:0]  tuser,
    input  wire        tvalid,
    output reg  [15:0] sof_any_cnt,
    output reg  [7:0]  sof_val_cnt
);

    always @(posedge wclk or negedge wrst_n) begin
        if (!wrst_n) begin
            sof_any_cnt <= 16'd0;
            sof_val_cnt <= 8'd0;
        end else begin
            if (tuser[0])         sof_any_cnt <= sof_any_cnt + 1'b1;
            if (tuser[0] && tvalid) sof_val_cnt <= sof_val_cnt + 1'b1;
        end
    end

endmodule

`default_nettype wire
