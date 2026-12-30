// cam_io_swap.v - runtime polarity / lane-order swap for the J11 MIPI camera
// interface (M1 bring-up debug feature).
//
// Why: the J11 lane pair P/N assignment was inferred from the kit UG table
// ("RX_x or RX_y" per pair) and never metered. If lane training never
// completes while the sensor streams (observed 2026-12-29: mbx0=0, mbx1
// frozen, sensor registers verified written via SCCB readback), the
// assignment is the prime suspect. Rebuilding the fabric per hypothesis
// costs ~2.5 h; this mux makes all 8 P/N combinations plus the lane-order
// swap runtime-selectable through mbx3[3:0] (counter slave, sysfs-exposed,
// reset value 0 = the PDC assignment -> no behavior change until written).
//
// ctrl bits (quasi-static, from the FABCLK domain; the mux is combinational
// and MIPI_TRAINING_LITE has AUTO_RE_TRAINING=1, so transients re-train):
//   [0] swap data pair 0 P/N   (B11 <-> C11)
//   [1] swap data pair 1 P/N   (A10 <-> B10)
//   [2] swap clock pair P/N    (B12 <-> A12)
//   [3] swap lane order        (lane0 <-> lane1, applied before per-pair swap)
//
// Verilog-2001, combinational, no clock/reset.
module cam_io_swap (
    input  wire [1:0] rxd_i,      // pad-side data P  (KIT MIPI_RXD[1:0])
    input  wire [1:0] rxd_n_i,    // pad-side data N  (KIT MIPI_RXD_N[1:0])
    input  wire       clk_p_i,    // pad-side clock P (KIT MIPI_RX_CLK_P)
    input  wire       clk_n_i,    // pad-side clock N (KIT MIPI_RX_CLK_N)
    input  wire [3:0] ctrl,       // mbx3[3:0]
    output wire [1:0] rxd_o,      // -> CAM_IOD_TIP_TOP RXD[1:0]
    output wire [1:0] rxd_n_o,    // -> CAM_IOD_TIP_TOP RXD_N[1:0]
    output wire       clk_p_o,    // -> CAM_IOD_TIP_TOP RX_CLK_P
    output wire       clk_n_o     // -> CAM_IOD_TIP_TOP RX_CLK_N
);
    // Lane-order swap first: which physical pair feeds logical lane L.
    // (2-bit lane swap = bit reversal: {rxd[0], rxd[1]}, NOT {rxd[1], rxd[0]}.)
    wire [1:0] rx_p_s = ctrl[3] ? {rxd_i[0],   rxd_i[1]}   : rxd_i;
    wire [1:0] rx_n_s = ctrl[3] ? {rxd_n_i[0], rxd_n_i[1]} : rxd_n_i;
    // Per-lane P/N swap.
    assign rxd_o[0]   = ctrl[0] ? rx_n_s[0] : rx_p_s[0];
    assign rxd_n_o[0] = ctrl[0] ? rx_p_s[0] : rx_n_s[0];
    assign rxd_o[1]   = ctrl[1] ? rx_n_s[1] : rx_p_s[1];
    assign rxd_n_o[1] = ctrl[1] ? rx_p_s[1] : rx_n_s[1];
    // Clock P/N swap.
    assign clk_p_o = ctrl[2] ? clk_n_i : clk_p_i;
    assign clk_n_o = ctrl[2] ? clk_p_i : clk_n_i;
endmodule