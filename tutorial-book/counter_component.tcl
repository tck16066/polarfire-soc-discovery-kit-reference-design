# Counter AXI4 Slave — HDL Core Declaration (full AXI4)
# Pattern: create_hdl_core + hdl_core_add_bif (from APB_PASS_THROUGH.tcl)
#
# Full AXI4 slave: all BIF signals mapped 1:1 against AMBA:AMBA4:AXI4:r0p0_0.
# This matches the FIC0 interconnect's slave ports exactly — no subset, no
# dangling signals. Connects to FIC0_INITIATOR:AXI4mslave2 with the same
# proven pattern as DMA_CONTROLLER (AXI4mslave0) and MSS_LSRAM (AXI4mslave1).
#
# Protocol scope: single-beat INCR transfers only (LEN==0). LEN>0 rejected with
# SLVERR. IDs echoed (ARID->RID, AWID->BID). WSTRB honored. IGNORABLE signals
# (LOCK/CACHE/PROT/QOS/REGION/USER) accepted and passed through or ignored.

create_hdl_core -file {hdl/counter_axi_slave.v} -module {counter_axi_slave} -library {work} -package {}

hdl_core_add_bif -hdl_core_name {counter_axi_slave} \
    -bif_definition {AMBA:AMBA4:AXI4:r0p0_0} \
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