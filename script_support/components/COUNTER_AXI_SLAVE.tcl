# Counter AXI4 Slave — HDL Core Declaration (full AXI4)
# Pattern: create_hdl_core + hdl_core_add_bif (from APB_PASS_THROUGH.tcl)
#
# Full AXI4 slave: all BIF signals mapped 1:1 against AMBA:AMBA4:AXI4:r0p0_0.
# This matches the FIC0 interconnect's slave ports exactly — no subset, no
# dangling signals. Connects to FIC0_INITIATOR:AXI4mslave2 with the same
# proven pattern as DMA_CONTROLLER (AXI4mslave0) and MSS_LSRAM (AXI4mslave1).
#
# Protocol scope: burst-capable INCR. Reads emit LEN+1 beats and assert RLAST on
# the final one; writes consume LEN+1 beats and return one B response after WLAST.
# IDs echoed (ARID->RID, AWID->BID); WSTRB honored. Unmapped single-beat reads get
# SLVERR (2'b10); burst filler beats get OKAY/0. IGNORABLE signals
# (LOCK/CACHE/PROT/QOS/REGION/USER) accepted and ignored.

create_hdl_core -file {hdl/counter_axi_slave.v} -module {counter_axi_slave} -library {work} -package {}

hdl_core_add_bif -hdl_core_name {counter_axi_slave} \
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