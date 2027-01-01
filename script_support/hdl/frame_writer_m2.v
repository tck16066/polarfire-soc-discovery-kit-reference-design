// ============================================================================
// frame_writer_m2.v — frame_writer with the decoder boundary contract baked in.
//
// SmartDesign's sd_instantiate_hdl_core has no parameter override mechanism
// (create_hdl_core takes -file/-module/-library/-package only; there is no
// parameter command in the Tcl set), so a plain instantiation of frame_writer
// gets BOUNDARY_MODE = 0 — external strobes — whose frame_start_i/frame_end_i
// are tied to GND in FIC_0_PERIPHERALS, and no frame would ever start.
//
// This wrapper bakes in the mode the capture path needs:
//   BOUNDARY_MODE = 2 : TUSER_I[0] (SOF) starts a frame and the falling edge
//                       of TUSER_I[3] (frame-valid) ends it; TLAST ignored
//                       (the capture_packer regenerates this framing).
//   FIFO_DEPTH    = 256 : frame_writer default (1024 did not fit placement).
//
// frame_writer.v itself is unchanged. Pure Verilog-2001.
// ============================================================================
`default_nettype none

module frame_writer_m2 (
    input  wire        ACLK,
    input  wire        ARESETn,

    // AXI4-Stream input from capture_packer (ACLK domain).
    input  wire [63:0] TDATA_I,
    input  wire [7:0]  TKEEP_I,
    input  wire        TLAST_I,
    input  wire [15:0] TUSER_I,
    input  wire        TVALID_I,
    input  wire        frame_start_i,
    input  wire        frame_end_i,

    // AXI4 master write channels (38-bit address, 64-bit data).
    output wire [7:0]  M_AWID,
    output wire [37:0] M_AWADDR,
    output wire [7:0]  M_AWLEN,
    output wire [2:0]  M_AWSIZE,
    output wire [1:0]  M_AWBURST,
    output wire        M_AWLOCK,
    output wire [3:0]  M_AWCACHE,
    output wire [2:0]  M_AWPROT,
    output wire [3:0]  M_AWQOS,
    output wire [3:0]  M_AWREGION,
    output wire        M_AWVALID,
    input  wire        M_AWREADY,
    output wire [0:0]  M_AWUSER,
    output wire [63:0] M_WDATA,
    output wire [7:0]  M_WSTRB,
    output wire        M_WLAST,
    output wire        M_WVALID,
    input  wire        M_WREADY,
    output wire [0:0]  M_WUSER,
    input  wire [7:0]  M_BID,
    input  wire [1:0]  M_BRESP,
    input  wire        M_BVALID,
    output wire        M_BREADY,
    output wire [0:0]  M_BUSER,

    // AXI4 master read channels (unused, tied off inside frame_writer).
    output wire [7:0]  M_ARID,
    output wire [37:0] M_ARADDR,
    output wire [7:0]  M_ARLEN,
    output wire [2:0]  M_ARSIZE,
    output wire [1:0]  M_ARBURST,
    output wire        M_ARLOCK,
    output wire [3:0]  M_ARCACHE,
    output wire [2:0]  M_ARPROT,
    output wire [3:0]  M_ARQOS,
    output wire [3:0]  M_ARREGION,
    output wire        M_ARVALID,
    input  wire        M_ARREADY,
    output wire [0:0]  M_ARUSER,
    input  wire [7:0]  M_RID,
    input  wire [63:0] M_RDATA,
    input  wire [1:0]  M_RRESP,
    input  wire        M_RLAST,
    input  wire        M_RVALID,
    output wire        M_RREADY,
    output wire [0:0]  M_RUSER,

    // 32-bit full-AXI CSR slave.
    input  wire [7:0]  AWID,
    input  wire [31:0] AWADDR,
    input  wire [7:0]  AWLEN,
    input  wire [2:0]  AWSIZE,
    input  wire [1:0]  AWBURST,
    input  wire        AWLOCK,
    input  wire [3:0]  AWCACHE,
    input  wire [2:0]  AWPROT,
    input  wire [3:0]  AWQOS,
    input  wire [3:0]  AWREGION,
    input  wire        AWVALID,
    output wire        AWREADY,
    input  wire [0:0]  AWUSER,
    input  wire [31:0] WDATA,
    input  wire [3:0]  WSTRB,
    input  wire        WLAST,
    input  wire        WVALID,
    output wire        WREADY,
    input  wire [0:0]  WUSER,
    output wire [7:0]  BID,
    output wire [1:0]  BRESP,
    output wire        BVALID,
    input  wire        BREADY,
    output wire [0:0]  BUSER,
    input  wire [7:0]  ARID,
    input  wire [31:0] ARADDR,
    input  wire [7:0]  ARLEN,
    input  wire [2:0]  ARSIZE,
    input  wire [1:0]  ARBURST,
    input  wire        ARLOCK,
    input  wire [3:0]  ARCACHE,
    input  wire [2:0]  ARPROT,
    input  wire [3:0]  ARQOS,
    input  wire [3:0]  ARREGION,
    input  wire        ARVALID,
    output wire        ARREADY,
    input  wire [0:0]  ARUSER,
    output wire [7:0]  RID,
    output wire [31:0] RDATA,
    output wire [1:0]  RRESP,
    output wire        RLAST,
    output wire        RVALID,
    input  wire        RREADY,
    output wire [0:0]  RUSER
);

    // Reset re-register.  ARESETn is the FIC-domain global reset: a very
    // high-fanout net (4.793 ns of net delay measured in the 80fd7ad build).
    // frame_writer's combinational reset/enable cone (fifo_data[*]:EN) was
    // timed from that net (worst FIC_0_CLK path, slack -1.013 ns).  Going
    // through a local flop gives the cone a short local net to start from.
    reg areset_q;
    always @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) areset_q <= 1'b0;
        else          areset_q <= 1'b1;
    end

    frame_writer #(
        .BOUNDARY_MODE (2),
        .FIFO_DEPTH    (256)
    ) u_fw (
        .ACLK          (ACLK),
        .ARESETn       (areset_q),
        .TDATA_I       (TDATA_I),
        .TKEEP_I       (TKEEP_I),
        .TLAST_I       (TLAST_I),
        .TUSER_I       (TUSER_I),
        .TVALID_I      (TVALID_I),
        .frame_start_i (frame_start_i),
        .frame_end_i   (frame_end_i),
        .M_AWID        (M_AWID),
        .M_AWADDR      (M_AWADDR),
        .M_AWLEN       (M_AWLEN),
        .M_AWSIZE      (M_AWSIZE),
        .M_AWBURST     (M_AWBURST),
        .M_AWLOCK      (M_AWLOCK),
        .M_AWCACHE     (M_AWCACHE),
        .M_AWPROT      (M_AWPROT),
        .M_AWQOS       (M_AWQOS),
        .M_AWREGION    (M_AWREGION),
        .M_AWVALID     (M_AWVALID),
        .M_AWREADY     (M_AWREADY),
        .M_AWUSER      (M_AWUSER),
        .M_WDATA       (M_WDATA),
        .M_WSTRB       (M_WSTRB),
        .M_WLAST       (M_WLAST),
        .M_WVALID      (M_WVALID),
        .M_WREADY      (M_WREADY),
        .M_WUSER       (M_WUSER),
        .M_BID         (M_BID),
        .M_BRESP       (M_BRESP),
        .M_BVALID      (M_BVALID),
        .M_BREADY      (M_BREADY),
        .M_BUSER       (M_BUSER),
        .M_ARID        (M_ARID),
        .M_ARADDR      (M_ARADDR),
        .M_ARLEN       (M_ARLEN),
        .M_ARSIZE      (M_ARSIZE),
        .M_ARBURST     (M_ARBURST),
        .M_ARLOCK      (M_ARLOCK),
        .M_ARCACHE     (M_ARCACHE),
        .M_ARPROT      (M_ARPROT),
        .M_ARQOS       (M_ARQOS),
        .M_ARREGION    (M_ARREGION),
        .M_ARVALID     (M_ARVALID),
        .M_ARREADY     (M_ARREADY),
        .M_ARUSER      (M_ARUSER),
        .M_RID         (M_RID),
        .M_RDATA       (M_RDATA),
        .M_RRESP       (M_RRESP),
        .M_RLAST       (M_RLAST),
        .M_RVALID      (M_RVALID),
        .M_RREADY      (M_RREADY),
        .M_RUSER       (M_RUSER),
        .AWID          (AWID),
        .AWADDR        (AWADDR),
        .AWLEN         (AWLEN),
        .AWSIZE        (AWSIZE),
        .AWBURST       (AWBURST),
        .AWLOCK        (AWLOCK),
        .AWCACHE       (AWCACHE),
        .AWPROT        (AWPROT),
        .AWQOS         (AWQOS),
        .AWREGION      (AWREGION),
        .AWVALID       (AWVALID),
        .AWREADY       (AWREADY),
        .AWUSER        (AWUSER),
        .WDATA         (WDATA),
        .WSTRB         (WSTRB),
        .WLAST         (WLAST),
        .WVALID        (WVALID),
        .WREADY        (WREADY),
        .WUSER         (WUSER),
        .BID           (BID),
        .BRESP         (BRESP),
        .BVALID        (BVALID),
        .BREADY        (BREADY),
        .BUSER         (BUSER),
        .ARID          (ARID),
        .ARADDR        (ARADDR),
        .ARLEN         (ARLEN),
        .ARSIZE        (ARSIZE),
        .ARBURST       (ARBURST),
        .ARLOCK        (ARLOCK),
        .ARCACHE       (ARCACHE),
        .ARPROT        (ARPROT),
        .ARQOS         (ARQOS),
        .ARREGION      (ARREGION),
        .ARVALID       (ARVALID),
        .ARREADY       (ARREADY),
        .ARUSER        (ARUSER),
        .RID           (RID),
        .RDATA         (RDATA),
        .RRESP         (RRESP),
        .RLAST         (RLAST),
        .RVALID        (RVALID),
        .RREADY        (RREADY),
        .RUSER         (RUSER)
    );

endmodule

`default_nettype wire
