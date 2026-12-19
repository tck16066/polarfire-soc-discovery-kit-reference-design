# Integration of counter_axi_slave into FIC_0_PERIPHERALS
# This patch adds the counter component and connects it to FIC0_INITIATOR:AXI4mslave2
#
# The counter is an AXI4-Lite slave (32-bit data, subset of AXI4).
# FIC0_INITIATOR's slave2 is configured for 32-bit data width (SLAVE2_DATA_WIDTH:32).
# The interconnect adapts protocols automatically — our Lite slave connects to the
# full AXI4 slave port, and unused signals (ID, LEN, BURST, etc.) are ignored.
#
# Address range: slave2 is 0x60020000-0x60020470 (~1 KiB), which fits our counter's
# two registers (0x00 = COUNTER, 0x04 = BASE) with plenty of room.

# Add counter_axi_slave instance
sd_instantiate_component -sd_name ${sd_name} -component_name {counter_axi_slave} -instance_name {COUNTER_AXI_SLAVE}

# Connect clock and reset
sd_connect_pins -sd_name ${sd_name} -pin_names {"ACLK" "COUNTER_AXI_SLAVE:ACLK"}
sd_connect_pins -sd_name ${sd_name} -pin_names {"ARESETN" "COUNTER_AXI_SLAVE:ARESETn"}

# Connect AXI4 slave interface to FIC0_INITIATOR's slave2 port
# The counter's AXI4SLAVE interface connects to the interconnect's AXI4mslave2 port
sd_connect_pins -sd_name ${sd_name} -pin_names {"FIC0_INITIATOR:AXI4mslave2" "COUNTER_AXI_SLAVE:AXI4SLAVE"}