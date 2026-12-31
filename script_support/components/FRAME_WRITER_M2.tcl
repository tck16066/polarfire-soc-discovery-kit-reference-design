# frame_writer_m2 — frame_writer with BOUNDARY_MODE=2 baked in (HDL+ core).
# Frame Writer — MIPI CSI-2 stream-to-DDR ring buffer with AXI4 CSR slave.
# Full AXI4 slave BIF for CSR; stream input and AXI4 master are scalar ports.
#
# The CSR slave uses the same AXI4 BIF pattern as COUNTER_AXI_SLAVE.tcl.
# The stream input (TDATA_I, TKEEP_I, TLAST_I, TUSER_I, TVALID_I, frame_start_i,
# frame_end_i) and AXI4 master write channels (M_AW*, M_W*, M_B*) are scalar
# ports connected manually in SmartDesign.

create_hdl_core -file {hdl/frame_writer_m2.v} -module {frame_writer_m2} -library {work} -package {}

hdl_core_add_bif -hdl_core_name {frame_writer_m2} \
    -bif_definition {AXI4:AMBA:AMBA4:slave} \
    -bif_name {AXI4SLAVE} \
    -signal_map {\
"AWID:AWID" \
"AWADDR:AWADDR" \
"AWLEN:AWLEN" \
"AWSIZE:AWSIZE" \
"AWBURST:AWBURST" \
"AWLOCK:AWLOCK" \
"AWCACHE:AWCACHE" \
"AWPROT:AWPROT" \
"AWQOS:AWQOS" \
"AWREGION:AWREGION" \
"AWVALID:AWVALID" \
"AWREADY:AWREADY" \
"AWUSER:AWUSER" \
"WDATA:WDATA" \
"WSTRB:WSTRB" \
"WLAST:WLAST" \
"WVALID:WVALID" \
"WREADY:WREADY" \
"WUSER:WUSER" \
"BID:BID" \
"BRESP:BRESP" \
"BVALID:BVALID" \
"BREADY:BREADY" \
"BUSER:BUSER" \
"ARID:ARID" \
"ARADDR:ARADDR" \
"ARLEN:ARLEN" \
"ARSIZE:ARSIZE" \
"ARBURST:ARBURST" \
"ARLOCK:ARLOCK" \
"ARCACHE:ARCACHE" \
"ARPROT:ARPROT" \
"ARQOS:ARQOS" \
"ARREGION:ARREGION" \
"ARVALID:ARVALID" \
"ARREADY:ARREADY" \
"ARUSER:ARUSER" \
"RID:RID" \
"RDATA:RDATA" \
"RRESP:RRESP" \
"RLAST:RLAST" \
"RVALID:RVALID" \
"RREADY:RREADY" \
"RUSER:RUSER" }

hdl_core_add_bif -hdl_core_name {frame_writer_m2} \
    -bif_definition {AXI4:AMBA:AMBA4:master} \
    -bif_name {AXI4MASTER} \
    -signal_map {\
"AWID:M_AWID" \
"AWADDR:M_AWADDR" \
"AWLEN:M_AWLEN" \
"AWSIZE:M_AWSIZE" \
"AWBURST:M_AWBURST" \
"AWLOCK:M_AWLOCK" \
"AWCACHE:M_AWCACHE" \
"AWPROT:M_AWPROT" \
"AWQOS:M_AWQOS" \
"AWREGION:M_AWREGION" \
"AWVALID:M_AWVALID" \
"AWREADY:M_AWREADY" \
"AWUSER:M_AWUSER" \
"WDATA:M_WDATA" \
"WSTRB:M_WSTRB" \
"WLAST:M_WLAST" \
"WVALID:M_WVALID" \
"WREADY:M_WREADY" \
"WUSER:M_WUSER" \
"BID:M_BID" \
"BRESP:M_BRESP" \
"BVALID:M_BVALID" \
"BREADY:M_BREADY" \
"BUSER:M_BUSER" \
"ARID:M_ARID" \
"ARADDR:M_ARADDR" \
"ARLEN:M_ARLEN" \
"ARSIZE:M_ARSIZE" \
"ARBURST:M_ARBURST" \
"ARLOCK:M_ARLOCK" \
"ARCACHE:M_ARCACHE" \
"ARPROT:M_ARPROT" \
"ARQOS:M_ARQOS" \
"ARREGION:M_ARREGION" \
"ARVALID:M_ARVALID" \
"ARREADY:M_ARREADY" \
"ARUSER:M_ARUSER" \
"RID:M_RID" \
"RDATA:M_RDATA" \
"RRESP:M_RRESP" \
"RLAST:M_RLAST" \
"RVALID:M_RVALID" \
"RREADY:M_RREADY" \
"RUSER:M_RUSER" }
