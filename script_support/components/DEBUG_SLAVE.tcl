# DEBUG_SLAVE — diagnostic always-responding AXI4 slave (signature 0xCAFEBABE)
# Mirrors COUNTER_AXI_SLAVE.tcl: create_hdl_core + hdl_core_add_bif (full AXI4 slave, 1:1 signal map).
# Connects to FIC0_INITIATOR:AXI4mslave3 @ 0x60030000.

create_hdl_core -file {hdl/debug_slave.v} -module {debug_slave} -library {work} -package {}

hdl_core_add_bif -hdl_core_name {debug_slave} \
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
