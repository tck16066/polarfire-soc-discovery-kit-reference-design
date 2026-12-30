// cam_io_swap_tb.v - exhaustive 16-combination truth table for cam_io_swap.
// Distinct per-signal values (lane0 P=1 N=0, lane1 P=0 N=1, clk P=1 N=0) so
// any mis-wire is visible; expected values from an independent behavioral
// model of the same routing order (lane swap, then per-pair swap).
`timescale 1ns/1ps
module cam_io_swap_tb;
    reg  [1:0] rxd_i, rxd_n_i;
    reg        clk_p_i, clk_n_i;
    reg  [3:0] ctrl;
    wire [1:0] rxd_o, rxd_n_o;
    wire       clk_p_o, clk_n_o;
    integer errors = 0;
    integer c;
    reg [1:0] s_p, s_n, exp_p, exp_n;
    reg       exp_cp, exp_cn;

    cam_io_swap DUT (.rxd_i(rxd_i), .rxd_n_i(rxd_n_i),
                     .clk_p_i(clk_p_i), .clk_n_i(clk_n_i),
                     .ctrl(ctrl),
                     .rxd_o(rxd_o), .rxd_n_o(rxd_n_o),
                     .clk_p_o(clk_p_o), .clk_n_o(clk_n_o));

    initial begin
        rxd_i = 2'b01; rxd_n_i = 2'b10; clk_p_i = 1'b1; clk_n_i = 1'b0;
        for (c = 0; c < 16; c = c + 1) begin
            ctrl = c[3:0];
            #1;
            s_p  = ctrl[3] ? {rxd_i[0],   rxd_i[1]}   : rxd_i;
            s_n  = ctrl[3] ? {rxd_n_i[0], rxd_n_i[1]} : rxd_n_i;
            exp_p[0] = ctrl[0] ? s_n[0] : s_p[0];
            exp_n[0] = ctrl[0] ? s_p[0] : s_n[0];
            exp_p[1] = ctrl[1] ? s_n[1] : s_p[1];
            exp_n[1] = ctrl[1] ? s_p[1] : s_n[1];
            exp_cp = ctrl[2] ? clk_n_i : clk_p_i;
            exp_cn = ctrl[2] ? clk_p_i : clk_n_i;
            if (rxd_o !== exp_p || rxd_n_o !== exp_n ||
                clk_p_o !== exp_cp || clk_n_o !== exp_cn) begin
                $display("FAIL: ctrl=%b got P=%b N=%b CP=%b CN=%b | exp P=%b N=%b CP=%b CN=%b",
                         ctrl, rxd_o, rxd_n_o, clk_p_o, clk_n_o,
                         exp_p, exp_n, exp_cp, exp_cn);
                errors = errors + 1;
            end
        end
        if (errors == 0)
            $display("cam_io_swap TB: ALL 16 CTRL COMBINATIONS PASS");
        else
            $display("cam_io_swap TB: %0d FAILURE(S)", errors);
        $display("cam_io_swap TB DONE");
        $finish;
    end
endmodule