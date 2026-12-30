// cam_io_swap.v - runtime polarity and lane-order swap for the J11 MIPI
// camera interface (M1 bring-up debug feature).
//
// The J11 lane pair P/N assignment was inferred from the kit UG table and
// never metered. If lane training never completes while the sensor streams,
// the assignment is the prime suspect. Rebuilding the fabric per hypothesis
// costs about 2.5 h; this mux makes all 8 P/N combinations plus the
// lane-order swap runtime-selectable through the mbx3 low nibble (counter
// slave, sysfs-exposed, reset value 0 = the PDC assignment, so there is no
// behavior change until written).
//
// ctrl bits (quasi-static, from the FABCLK domain; the mux is
// combinational and MIPI_TRAINING_LITE has AUTO_RE_TRAINING=1, so
// transients re-train):
//   bit 0: swap data pair 0 P/N (pins B11 and C11)
//   bit 1: swap data pair 1 P/N (pins A10 and B10)
//   bit 2: swap clock pair P/N (pins B12 and A12)
//   bit 3: swap lane order (lane 0 and lane 1, applied before pair swap)
//
// Verilog-2001, combinational, no clock, no reset.
// Style note: plain declarations + assigns only (no net initializers) -
// Libero core generation silently skipped this file when the lane-swap
// wires used ternary+concat net initializers (v3 build 1 failure).
module cam_io_swap (
    input  wire [1:0] rxd_i,
    input  wire [1:0] rxd_n_i,
    input  wire       clk_p_i,
    input  wire       clk_n_i,
    input  wire [3:0] ctrl,
    output wire [1:0] rxd_o,
    output wire [1:0] rxd_n_o,
    output wire       clk_p_o,
    output wire       clk_n_o
);
    wire [1:0] rx_p_s;
    wire [1:0] rx_n_s;

    // Lane-order swap first: which physical pair feeds logical lane L.
    // (2-bit lane swap = bit reversal.)
    assign rx_p_s = ctrl[3] ? {rxd_i[0], rxd_i[1]} : rxd_i;
    assign rx_n_s = ctrl[3] ? {rxd_n_i[0], rxd_n_i[1]} : rxd_n_i;

    // Per-lane P/N swap.
    assign rxd_o[0] = ctrl[0] ? rx_n_s[0] : rx_p_s[0];
    assign rxd_n_o[0] = ctrl[0] ? rx_p_s[0] : rx_n_s[0];
    assign rxd_o[1] = ctrl[1] ? rx_n_s[1] : rx_p_s[1];
    assign rxd_n_o[1] = ctrl[1] ? rx_p_s[1] : rx_n_s[1];

    // Clock P/N swap.
    assign clk_p_o = ctrl[2] ? clk_n_i : clk_p_i;
    assign clk_n_o = ctrl[2] ? clk_p_i : clk_n_i;
endmodule