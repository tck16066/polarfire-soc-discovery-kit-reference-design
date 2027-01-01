`timescale 1ns/1ps
module sof_gap_tb;
    reg wclk = 0, wrst_n = 0, rclk = 0, rrst_n = 0;
    reg wr_en = 0, wlast = 0;
    reg [63:0] wdata = 64'd0;
    reg [7:0]  wkeep = 8'd0;
    reg [3:0]  wuser = 4'd0;
    wire wfull;
    wire [9:0] rdata;
    wire [7:0] rkeep;
    wire rlast, rvalid, rempty;
    wire [15:0] ruser;

    capture_cdc_raw10 dut (
        .wclk(wclk), .wrst_n(wrst_n), .wr_en(wr_en), .wdata(wdata), .wkeep(wkeep),
        .wlast(wlast), .wuser(wuser), .wfull(wfull),
        .rclk(rclk), .rrst_n(rrst_n), .rdata(rdata), .rkeep(rkeep), .rlast(rlast),
        .ruser(ruser), .rvalid(rvalid), .rempty(rempty)
    );

    always #5 wclk = ~wclk;
    always #4 rclk = ~rclk;

    integer errors = 0;
    reg seen_valid = 0;
    reg [15:0] seen_user = 0;

    always @(posedge rclk) begin
        if (rvalid && !seen_valid) begin
            seen_valid <= 1'b1;
            seen_user  <= ruser;
        end
    end

    initial begin
        #50 wrst_n = 1; rrst_n = 1;
        // SOF pulse in blanking: wuser[0] high, TVALID (wr_en) low
        #100 wuser = 4'b0001; #10 wuser = 4'b0000;
        #50;
        // next pixel beat
        wr_en = 1; wdata = 64'h0000_0000_0000_02A5; wkeep = 8'hFF; #10 wr_en = 0;
        #200;
        if (!seen_valid || seen_user[0] !== 1'b1) begin
            $display("FAIL: SOF pulse during TVALID=0 was not attached to the next beat (rvalid=%b ruser=%b)", seen_valid, seen_user);
            errors = errors + 1;
        end else begin
            $display("PASS: SOF pulse during TVALID=0 attached to next beat (ruser=%b)", seen_user);
        end
        if (errors == 0) $display("SOF-GAP TB: PASS"); else $display("SOF-GAP TB: %0d ERROR(S)", errors);
        $finish;
    end
endmodule
