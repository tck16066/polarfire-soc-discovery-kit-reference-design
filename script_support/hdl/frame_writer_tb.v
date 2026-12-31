`timescale 1ns/1ps
`default_nettype none

module frame_writer_tb;
    parameter integer BOUNDARY_MODE = 0; // 0=external, 1=explicit TLAST, 2=decoder frame-valid
    parameter integer FIFO_DEPTH = 32;

    reg ACLK = 1'b0;
    reg ARESETn = 1'b0;
    always #5 ACLK = ~ACLK;

    // Decoder stream input (there is deliberately no TREADY).
    reg [63:0] TDATA_I = 64'd0;
    reg [7:0]  TKEEP_I = 8'd0;
    reg        TLAST_I = 1'b0;
    reg [15:0] TUSER_I = 16'd0;
    reg        TVALID_I = 1'b0;
    reg        frame_start_i = 1'b0;
    reg        frame_end_i = 1'b0;

    // AXI4 master write channel.
    wire [7:0]  M_AWID;
    wire [37:0] M_AWADDR;
    wire [7:0]  M_AWLEN;
    wire [2:0]  M_AWSIZE;
    wire [1:0]  M_AWBURST;
    wire        M_AWLOCK;
    wire [3:0]  M_AWCACHE;
    wire [2:0]  M_AWPROT;
    wire [3:0]  M_AWQOS;
    wire [3:0]  M_AWREGION;
    wire        M_AWVALID;
    wire        M_AWREADY;
    wire [0:0]  M_AWUSER;
    wire [63:0] M_WDATA;
    wire [7:0]  M_WSTRB;
    wire        M_WLAST;
    wire        M_WVALID;
    wire        M_WREADY;
    wire [0:0]  M_WUSER;
    reg  [7:0]  M_BID = 8'd0;
    reg  [1:0]  M_BRESP = 2'b00;
    reg         M_BVALID = 1'b0;
    wire        M_BREADY;
    wire [0:0]  M_BUSER;

    // Unused AXI4 master read channel.
    wire [7:0]  M_ARID;
    wire [37:0] M_ARADDR;
    wire [7:0]  M_ARLEN;
    wire [2:0]  M_ARSIZE;
    wire [1:0]  M_ARBURST;
    wire        M_ARLOCK;
    wire [3:0]  M_ARCACHE;
    wire [2:0]  M_ARPROT;
    wire [3:0]  M_ARQOS;
    wire [3:0]  M_ARREGION;
    wire        M_ARVALID;
    reg         M_ARREADY = 1'b0;
    wire [0:0]  M_ARUSER;
    reg  [7:0]  M_RID = 8'd0;
    reg  [63:0] M_RDATA = 64'd0;
    reg  [1:0]  M_RRESP = 2'b00;
    reg         M_RLAST = 1'b0;
    reg         M_RVALID = 1'b0;
    wire        M_RREADY;
    wire [0:0]  M_RUSER;

    // 32-bit full-AXI CSR slave.
    reg  [7:0]  AWID = 8'd0;
    reg  [31:0] AWADDR = 32'd0;
    reg  [7:0]  AWLEN = 8'd0;
    reg  [2:0]  AWSIZE = 3'd2;
    reg  [1:0]  AWBURST = 2'b01;
    reg         AWLOCK = 1'b0;
    reg  [3:0]  AWCACHE = 4'd0;
    reg  [2:0]  AWPROT = 3'd0;
    reg  [3:0]  AWQOS = 4'd0;
    reg  [3:0]  AWREGION = 4'd0;
    reg         AWVALID = 1'b0;
    wire        AWREADY;
    reg  [0:0]  AWUSER = 1'b0;
    reg  [31:0] WDATA = 32'd0;
    reg  [3:0]  WSTRB = 4'd0;
    reg         WLAST = 1'b0;
    reg         WVALID = 1'b0;
    wire        WREADY;
    reg  [0:0]  WUSER = 1'b0;
    wire [7:0]  BID;
    wire [1:0]  BRESP;
    wire        BVALID;
    reg         BREADY = 1'b0;
    wire [0:0]  BUSER;
    reg  [7:0]  ARID = 8'd0;
    reg  [31:0] ARADDR = 32'd0;
    reg  [7:0]  ARLEN = 8'd0;
    reg  [2:0]  ARSIZE = 3'd2;
    reg  [1:0]  ARBURST = 2'b01;
    reg         ARLOCK = 1'b0;
    reg  [3:0]  ARCACHE = 4'd0;
    reg  [2:0]  ARPROT = 3'd0;
    reg  [3:0]  ARQOS = 4'd0;
    reg  [3:0]  ARREGION = 4'd0;
    reg         ARVALID = 1'b0;
    wire        ARREADY;
    reg  [0:0]  ARUSER = 1'b0;
    wire [7:0]  RID;
    wire [31:0] RDATA;
    wire [1:0]  RRESP;
    wire        RLAST;
    wire        RVALID;
    reg         RREADY = 1'b0;
    wire [0:0]  RUSER;

    frame_writer #(
        .BOUNDARY_MODE(BOUNDARY_MODE),
        .FIFO_DEPTH(FIFO_DEPTH)
    ) dut (.*);

    // A small AXI4 slave model checks bursts and returns write responses.
    reg [63:0] mem [0:8191];
    integer stall_mode = 0; // 0=no stall, 1=burst backpressure, 2=W stuck (overflow test)
    integer stall_counter = 0;
    assign M_AWREADY = (stall_mode == 1) ? ((stall_counter % 3) != 0) : 1'b1;
    assign M_WREADY  = (stall_mode == 2) ? 1'b0 :
                       (stall_mode == 1) ? ((stall_counter % 4) != 0) : 1'b1;

    reg [37:0] model_awaddr = 38'd0;
    reg [7:0]  model_awlen = 8'd0;
    reg        model_aw_active = 1'b0;
    integer    model_wbeat = 0;
    integer    model_bursts = 0;
    integer    model_beats = 0;
    integer    model_errors = 0;
    integer    j;

    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            stall_counter <= 0;
            model_awaddr <= 38'd0;
            model_awlen <= 8'd0;
            model_aw_active <= 1'b0;
            model_wbeat <= 0;
            model_bursts <= 0;
            model_beats <= 0;
            model_errors <= 0;
            M_BVALID <= 1'b0;
            M_BRESP <= 2'b00;
            M_BID <= 8'd0;
        end else begin
            stall_counter <= stall_counter + 1;
            if (M_BVALID && M_BREADY)
                M_BVALID <= 1'b0;

            if (M_AWVALID && M_AWREADY) begin
                model_awaddr <= M_AWADDR;
                model_awlen <= M_AWLEN;
                model_wbeat <= 0;
                model_aw_active <= 1'b1;
                model_bursts <= model_bursts + 1;
            end

            if (M_WVALID && M_WREADY) begin
                if (!model_aw_active) begin
                    model_errors <= model_errors + 1;
                    $display("FAIL: W beat without an AW burst");
                end else begin
                    mem[model_awaddr[15:3] + model_wbeat] <= M_WDATA;
                    if (M_WLAST !== (model_wbeat == model_awlen)) begin
                        model_errors <= model_errors + 1;
                        $display("FAIL: WLAST=%b at beat %0d of AWLEN=%0d",
                                 M_WLAST, model_wbeat, model_awlen);
                    end
                    if (model_wbeat == model_awlen) begin
                        model_aw_active <= 1'b0;
                        M_BVALID <= 1'b1;
                        M_BRESP <= 2'b00;
                        M_BID <= 8'd0;
                        model_beats <= model_beats + 1;
                    end else begin
                        model_wbeat <= model_wbeat + 1;
                    end
                end
            end
        end
    end

    integer errors = 0;
    integer f;
    integer k;
    reg [31:0] value;
    reg [31:0] value_b;
    reg [31:0] expected;

    task csr_write(input [7:0] addr, input [31:0] data);
        begin
            @(negedge ACLK);
            AWID = 8'h12; AWADDR = {24'd0, addr}; AWLEN = 8'd0;
            AWSIZE = 3'd2; AWBURST = 2'b01; AWVALID = 1'b1;
            while (!AWREADY) @(negedge ACLK);
            @(negedge ACLK); AWVALID = 1'b0;
            WDATA = data; WSTRB = 4'hF; WLAST = 1'b1; WVALID = 1'b1;
            while (!WREADY) @(negedge ACLK);
            @(negedge ACLK); WVALID = 1'b0; WLAST = 1'b0; BREADY = 1'b1;
            while (!BVALID) @(negedge ACLK);
            if (BRESP !== 2'b00) begin
                $display("FAIL: CSR write %02x response %b", addr, BRESP);
                errors = errors + 1;
            end
            if (BID !== 8'h12) begin
                $display("FAIL: CSR write ID %02x", BID);
                errors = errors + 1;
            end
            @(negedge ACLK); BREADY = 1'b0;
        end
    endtask

    task csr_read(input [7:0] addr, output [31:0] data);
        begin
            @(negedge ACLK);
            ARID = 8'h34; ARADDR = {24'd0, addr}; ARLEN = 8'd0;
            ARSIZE = 3'd2; ARBURST = 2'b01; ARVALID = 1'b1;
            while (!ARREADY) @(negedge ACLK);
            @(negedge ACLK); ARVALID = 1'b0; RREADY = 1'b1;
            while (!RVALID) @(negedge ACLK);
            data = RDATA;
            if (RRESP !== 2'b00) begin
                $display("FAIL: CSR read %02x response %b", addr, RRESP);
                errors = errors + 1;
            end
            if (RID !== 8'h34 || RLAST !== 1'b1) begin
                $display("FAIL: CSR read ID/LAST %02x/%b", RID, RLAST);
                errors = errors + 1;
            end
            @(negedge ACLK); RREADY = 1'b0;
        end
    endtask

    task csr_write_burst2(input [31:0] addr0, input [31:0] data0,
                          input [31:0] addr1, input [31:0] data1);
        begin
            @(negedge ACLK);
            AWID = 8'h5A; AWADDR = addr0; AWLEN = 8'd1;
            AWSIZE = 3'd2; AWBURST = 2'b01; AWVALID = 1'b1; BREADY = 1'b1;
            while (!AWREADY) @(negedge ACLK);
            @(negedge ACLK); AWVALID = 1'b0;
            WDATA = data0; WSTRB = 4'hF; WLAST = 1'b0; WVALID = 1'b1;
            while (!WREADY) @(negedge ACLK);
            @(negedge ACLK); WDATA = data1; WLAST = 1'b1;
            while (!WREADY) @(negedge ACLK);
            @(negedge ACLK); WVALID = 1'b0; WLAST = 1'b0;
            while (!BVALID) @(negedge ACLK);
            if (BRESP !== 2'b00 || BID !== 8'h5A) begin
                $display("FAIL: CSR burst write response/ID %b/%02x", BRESP, BID);
                errors = errors + 1;
            end
            @(negedge ACLK); BREADY = 1'b0;
        end
    endtask

    task csr_read_burst2(input [31:0] addr0, output [31:0] data0,
                         input [31:0] addr1, output [31:0] data1);
        begin
            @(negedge ACLK);
            ARID = 8'h6B; ARADDR = addr0; ARLEN = 8'd1;
            ARSIZE = 3'd2; ARBURST = 2'b01; ARVALID = 1'b1; RREADY = 1'b1;
            while (!ARREADY) @(negedge ACLK);
            @(negedge ACLK); ARVALID = 1'b0;
            while (!RVALID) @(negedge ACLK);
            data0 = RDATA;
            if (RRESP !== 2'b00 || RID !== 8'h6B || RLAST !== 1'b0) begin
                $display("FAIL: CSR burst read beat0 response/ID/LAST %b/%02x/%b",
                         RRESP, RID, RLAST);
                errors = errors + 1;
            end
            @(negedge ACLK);
            while (!RVALID) @(negedge ACLK);
            data1 = RDATA;
            if (RRESP !== 2'b00 || RID !== 8'h6B || RLAST !== 1'b1) begin
                $display("FAIL: CSR burst read beat1 response/ID/LAST %b/%02x/%b",
                         RRESP, RID, RLAST);
                errors = errors + 1;
            end
            @(negedge ACLK); RREADY = 1'b0;
        end
    endtask

    task check_reg(input [7:0] addr, input [31:0] exp);
        reg [31:0] got;
        begin
            csr_read(addr, got);
            if (got !== exp) begin
                $display("FAIL: CSR %02x got %08x expected %08x", addr, got, exp);
                errors = errors + 1;
            end
        end
    endtask

    task reset_dut;
        begin
            ARESETn = 1'b0;
            TVALID_I = 1'b0; TLAST_I = 1'b0; TUSER_I = 16'd0;
            frame_start_i = 1'b0; frame_end_i = 1'b0;
            stall_mode = 0;
            repeat (4) @(negedge ACLK);
            ARESETn = 1'b1;
            repeat (2) @(negedge ACLK);
        end
    endtask

    task configure(input [31:0] base, input [31:0] slot_bytes);
        begin
            csr_write(8'h04, base);
            csr_write(8'h08, 32'd0);
            csr_write(8'h0C, slot_bytes);
            csr_write(8'h00, 32'd1);
        end
    endtask

    function [63:0] pattern(input integer fid, input integer beat);
        begin
            pattern = 64'h1000000000000000 + (fid * 64'h100000000) + beat;
        end
    endfunction

    task send_frame(input integer fid, input integer beats);
        integer n;
        reg [63:0] d;
        begin
            @(negedge ACLK);
            if (BOUNDARY_MODE == 0) begin
                frame_start_i = 1'b1;
                frame_end_i = 1'b0;
                TVALID_I = 1'b0;
                @(negedge ACLK);
                frame_start_i = 1'b0;
            end
            for (n = 0; n < beats; n = n + 1) begin
                d = pattern(fid, n);
                TDATA_I = d;
                TKEEP_I = 8'hFF;
                TUSER_I = 16'd0;
                TLAST_I = 1'b0;
                if (BOUNDARY_MODE == 2) begin
                    // The readable decoder drives frame-valid in TUSER[3].
                    TUSER_I = 16'h0008;
                    if (n == 0)
                        TUSER_I = 16'h0009;
                end else begin
                    if (BOUNDARY_MODE != 0 && n == 0)
                        TUSER_I = 16'h0001;
                    if (n == beats - 1)
                        TLAST_I = 1'b1;
                end
                if ((n == beats - 1) && (BOUNDARY_MODE == 0))
                    frame_end_i = 1'b1;
                TVALID_I = 1'b1;
                @(negedge ACLK);
            end
            TVALID_I = 1'b0;
            TLAST_I = 1'b0;
            TUSER_I = 16'd0; // mode 2: frame-valid falls after the last beat
            frame_start_i = 1'b0;
            frame_end_i = 1'b0;
        end
    endtask

    task wait_frames(input integer target);
        integer timeout;
        reg [31:0] got;
        begin
            got = 0;
            timeout = 0;
            while (got < target && timeout < 300) begin
                csr_read(8'h20, got);
                timeout = timeout + 1;
            end
            if (got < target) begin
                $display("FAIL: timed out waiting for frame count %0d (got %0d)", target, got);
                errors = errors + 1;
            end
        end
    endtask

    task check_mem(input [31:0] addr, input [63:0] exp);
        begin
            if (mem[addr[15:3]] !== exp) begin
                $display("FAIL: mem[%08x] got %016x expected %016x",
                         addr, mem[addr[15:3]], exp);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        for (j = 0; j < 8192; j = j + 1)
            mem[j] = 64'd0;
        $display("=== frame_writer test: BOUNDARY_MODE=%0d FIFO_DEPTH=%0d ===",
                 BOUNDARY_MODE, FIFO_DEPTH);
        reset_dut();
        check_reg(8'h00, 32'd0);       // CONTROL reset
        check_reg(8'h0C, 32'h00800000); // 8 MiB default slot

        if (BOUNDARY_MODE == 0) begin
            configure(32'h00001000, 32'h00000100); // 256-byte slots in TB

            // Eight frames fill the ring; a stall during frame 3 exercises AXI backpressure.
            for (f = 0; f < 8; f = f + 1) begin
                if (f == 3) stall_mode = 1;
                send_frame(f, 4);
                if (f == 3) stall_mode = 0;
                wait_frames(f + 1);
            end
            check_reg(8'h1C, 32'd8); // VALID_COUNT
            check_reg(8'h14, 32'd0); // WRITE_INDEX wrapped
            check_reg(8'h18, 32'd0); // READ_INDEX oldest
            check_reg(8'h24, 32'd0); // no overwrite yet
            check_reg(8'h2C, 32'd32); // last frame bytes
            check_mem(32'h00001000, pattern(0, 0));
            check_mem(32'h00001000 + 3*8, pattern(0, 3));
            check_mem(32'h00001000 + 7*32'h100, pattern(7, 0));

            // Ninth frame overwrites slot zero, the oldest frame.
            send_frame(8, 4);
            wait_frames(9);
            check_reg(8'h1C, 32'd8);
            check_reg(8'h14, 32'd1);
            check_reg(8'h18, 32'd1);
            check_reg(8'h24, 32'd1);
            check_reg(8'h20, 32'd9);
            check_mem(32'h00001000, pattern(8, 0));
            check_mem(32'h00001000 + 3*8, pattern(8, 3));
            check_mem(32'h00001000 + 32'h100, pattern(1, 0));

            // A 20-beat frame must produce multiple AXI bursts under backpressure.
            reset_dut();
            configure(32'h00002000, 32'h00000400);
            stall_mode = 1;
            send_frame(9, 20);
            stall_mode = 0;
            wait_frames(1);
            if (model_bursts < 2) begin
                $display("FAIL: expected multiple AXI bursts, got %0d", model_bursts);
                errors = errors + 1;
            end
            check_mem(32'h00002000, pattern(9, 0));
            check_mem(32'h00002000 + 19*8, pattern(9, 19));

            // With WREADY stuck low, a 40-beat frame exceeds the 32-beat FIFO.
            // The core must flag overflow rather than silently lose data.
            reset_dut();
            configure(32'h00003000, 32'h00000400);
            stall_mode = 2;
            send_frame(10, 40);
            stall_mode = 0;
            repeat (20) @(negedge ACLK);
            csr_read(8'h10, value);
            if (value[4] !== 1'b1) begin
                $display("FAIL: FIFO overflow status not set: STATUS=%08x", value);
                errors = errors + 1;
            end
            if (model_errors != 0) begin
                $display("FAIL: AXI model errors=%0d", model_errors);
                errors = errors + 1;
            end
            csr_write_burst2(32'h00000004, 32'h00006000,
                             32'h00000008, 32'd0);
            csr_read_burst2(32'h00000004, value,
                            32'h00000008, value_b);
            if (value !== 32'h00006000 || value_b !== 32'd0) begin
                $display("FAIL: CSR burst data %08x/%08x", value, value_b);
                errors = errors + 1;
            end
        end else if (BOUNDARY_MODE == 2) begin
            // Decoder-like stream: no TLAST; TUSER[3] falls after the last beat.
            configure(32'h00005000, 32'h00000100);
            send_frame(12, 5);
            wait_frames(1);
            check_reg(8'h20, 32'd1);
            check_reg(8'h2C, 32'd40);
            check_mem(32'h00005000, pattern(12, 0));
            check_mem(32'h00005000 + 4*8, pattern(12, 4));
            if (model_errors != 0) begin
                $display("FAIL: AXI model errors=%0d", model_errors);
                errors = errors + 1;
            end
        end else begin
            // Explicit generic TLAST mode: TUSER[0] is SOF and TLAST is EOF.
            configure(32'h00004000, 32'h00000100);
            send_frame(11, 4);
            wait_frames(1);
            check_reg(8'h20, 32'd1);
            check_reg(8'h2C, 32'd32);
            check_mem(32'h00004000, pattern(11, 0));
            check_mem(32'h00004000 + 3*8, pattern(11, 3));
            if (model_errors != 0) begin
                $display("FAIL: AXI model errors=%0d", model_errors);
                errors = errors + 1;
            end
        end

        if (errors == 0)
            $display("=== ALL FRAME_WRITER TESTS PASSED ===");
        else
            $display("=== %0d FRAME_WRITER TEST FAILURES ===", errors);
        $finish;
    end

    initial begin
        #20000000;
        $display("=== FRAME_WRITER TEST TIMEOUT ===");
        $fatal(1, "timeout");
    end
endmodule

`default_nettype wire
