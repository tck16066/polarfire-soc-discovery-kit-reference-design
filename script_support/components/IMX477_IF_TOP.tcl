# Creating SmartDesign "IMX477_IF_TOP"
# Milestone 1 (mipi-csi2-rx): top of the MIPI CSI-2 RX chain for the RPi HQ
# (IMX477) camera on J11. Mirrors the video-kit IMX334_IF_TOP with:
#   - 2 lanes instead of 4 (L2/L3 wiring removed)
#   - decoder 6.0.0 port names: PIXEL_CLOCK_I (was PARALLEL_CLOCK_I),
#     DATA_PXL0_O (was DATA_O), TRAINING_DONE_I[1:0] per-lane bus (was scalar),
#     FRAME_VALID_VC0..3_O (was FRAME_VALID_O), LP inputs N-side only
#     (5.1.0's L*_LP_DATA_I P-side ports no longer exist)
#   - TRAINING_DONE_I[1:0] both bits driven from the synchronized aggregate
#     DFN1_2_Q net (DFN1_2:Q = synced training_done_o; clean release, same
#     domain as the decoder's CAM_CLOCK_I)
#   - no AXI4-Lite bus interface port: M1 observes via hard ports only; the
#     decoder CSR block is tied off (revisit for M2 capture via the FIC0 map)
#   - camera_status HDL core drives cam_en (Y14 hard-tie), LED3 (sticky link)
#     and LED4 (~1 Hz frame heartbeat), plus cam_link/frame_toggle for the
#     counter slave's hardware-driven MBX0/MBX1 (mailbox observation — the
#     operator cannot see the LEDs; state is read via sysfs mbx attributes)
#   - RESET_CAM_DEC/RESET_CAM_PIX tie INIT_DONE/FPGA_POR_N to VCC (the kit fed
#     a top-level INIT_DONE port; ours is gated by EXT_RST_N <- DFN1_2_Q and
#     PLL_LOCK <- DFN1_1_Q, which is strictly later than fabric init anyway)
set sd_name {IMX477_IF_TOP}
create_smartdesign -sd_name ${sd_name}

# Disable auto promotion of pins of type 'pad'
auto_promote_pad_pins -promote_all 0

# Create top level Scalar Ports
sd_create_scalar_port -sd_name ${sd_name} -port_name {ACLK_I} -port_direction {IN}
sd_create_scalar_port -sd_name ${sd_name} -port_name {ARESETN_I} -port_direction {IN}
sd_create_scalar_port -sd_name ${sd_name} -port_name {ARST_N} -port_direction {IN}
sd_create_scalar_port -sd_name ${sd_name} -port_name {TRNG_RST_N} -port_direction {IN}
sd_create_scalar_port -sd_name ${sd_name} -port_name {MIPI_RX_CLK_N} -port_direction {IN} -port_is_pad {1}
sd_create_scalar_port -sd_name ${sd_name} -port_name {MIPI_RX_CLK_P} -port_direction {IN} -port_is_pad {1}

sd_create_scalar_port -sd_name ${sd_name} -port_name {cam_en} -port_direction {OUT}
sd_create_scalar_port -sd_name ${sd_name} -port_name {led_link} -port_direction {OUT}
sd_create_scalar_port -sd_name ${sd_name} -port_name {led_frame} -port_direction {OUT}
sd_create_scalar_port -sd_name ${sd_name} -port_name {cam_link} -port_direction {OUT}
sd_create_scalar_port -sd_name ${sd_name} -port_name {frame_toggle} -port_direction {OUT}
sd_create_scalar_port -sd_name ${sd_name} -port_name {rxclk_obs} -port_direction {OUT}
sd_create_scalar_port -sd_name ${sd_name} -port_name {pll_lock_obs} -port_direction {OUT}
sd_create_scalar_port -sd_name ${sd_name} -port_name {clk_train_err} -port_direction {OUT}
sd_create_scalar_port -sd_name ${sd_name} -port_name {clk_train_done} -port_direction {OUT}
sd_create_scalar_port -sd_name ${sd_name} -port_name {l1_train_done} -port_direction {OUT}
sd_create_scalar_port -sd_name ${sd_name} -port_name {l0_train_done} -port_direction {OUT}

# Create top level Bus Ports
sd_create_bus_port -sd_name ${sd_name} -port_name {MIPI_RXD_N} -port_direction {IN} -port_range {[1:0]} -port_is_pad {1}
sd_create_bus_port -sd_name ${sd_name} -port_name {MIPI_RXD} -port_direction {IN} -port_range {[1:0]} -port_is_pad {1}
# M2 pixel-validity tap outputs (decoder packet-header fields, whole-bus ports,
# no pin slicing; kit top -> FIC_0_PERIPHERALS -> counter_axi_slave MBX0)
sd_create_bus_port -sd_name ${sd_name} -port_name {DATA_TYPE_OBS} -port_direction {OUT} -port_range {[7:0]}
sd_create_bus_port -sd_name ${sd_name} -port_name {WORD_COUNT_OBS} -port_direction {OUT} -port_range {[15:0]}

# Add AND2_0 instance (training-reset gate: synced TRNG reset AND synced PLL lock)
sd_instantiate_macro -sd_name ${sd_name} -macro_name {AND2} -instance_name {AND2_0}

# Add RESET_CAM_DEC instance (decoder reset, clocked by RX_CLK_G, released by
# synchronized training_done; constant ties mirror kit CORERESET_PF_C2_0)
sd_instantiate_component -sd_name ${sd_name} -component_name {CORERESET} -instance_name {RESET_CAM_DEC}
sd_connect_pins_to_constant -sd_name ${sd_name} -pin_names {RESET_CAM_DEC:BANK_x_VDDI_STATUS} -value {VCC}
sd_connect_pins_to_constant -sd_name ${sd_name} -pin_names {RESET_CAM_DEC:BANK_y_VDDI_STATUS} -value {VCC}
sd_connect_pins_to_constant -sd_name ${sd_name} -pin_names {RESET_CAM_DEC:SS_BUSY} -value {GND}
sd_connect_pins_to_constant -sd_name ${sd_name} -pin_names {RESET_CAM_DEC:FF_US_RESTORE} -value {GND}
sd_connect_pins_to_constant -sd_name ${sd_name} -pin_names {RESET_CAM_DEC:FPGA_POR_N} -value {VCC}
sd_connect_pins_to_constant -sd_name ${sd_name} -pin_names {RESET_CAM_DEC:INIT_DONE} -value {VCC}
sd_mark_pins_unused -sd_name ${sd_name} -pin_names {RESET_CAM_DEC:PLL_POWERDOWN_B}

# Add RESET_CAM_PIX instance (parallel-domain reset, clocked by PARALLEL_CLK)
sd_instantiate_component -sd_name ${sd_name} -component_name {CORERESET} -instance_name {RESET_CAM_PIX}
sd_connect_pins_to_constant -sd_name ${sd_name} -pin_names {RESET_CAM_PIX:BANK_x_VDDI_STATUS} -value {VCC}
sd_connect_pins_to_constant -sd_name ${sd_name} -pin_names {RESET_CAM_PIX:BANK_y_VDDI_STATUS} -value {VCC}
sd_connect_pins_to_constant -sd_name ${sd_name} -pin_names {RESET_CAM_PIX:SS_BUSY} -value {GND}
sd_connect_pins_to_constant -sd_name ${sd_name} -pin_names {RESET_CAM_PIX:FF_US_RESTORE} -value {GND}
sd_connect_pins_to_constant -sd_name ${sd_name} -pin_names {RESET_CAM_PIX:FPGA_POR_N} -value {VCC}
sd_connect_pins_to_constant -sd_name ${sd_name} -pin_names {RESET_CAM_PIX:INIT_DONE} -value {VCC}
sd_mark_pins_unused -sd_name ${sd_name} -pin_names {RESET_CAM_PIX:PLL_POWERDOWN_B}

# Add DFN1_0 instance (syncs TRNG_RST_N into PARALLEL_CLK domain)
sd_instantiate_macro -sd_name ${sd_name} -macro_name {DFN1} -instance_name {DFN1_0}

# Add DFN1_1 instance (syncs PLL lock into PARALLEL_CLK domain)
sd_instantiate_macro -sd_name ${sd_name} -macro_name {DFN1} -instance_name {DFN1_1}

# Add DFN1_2 instance (syncs training_done into RX_CLK_G domain; its Q is the
# reset-release + link-indicator source)
sd_instantiate_macro -sd_name ${sd_name} -macro_name {DFN1} -instance_name {DFN1_2}

# Add mipi_ip_0 instance (decoder 6.0.0, 2-lane static RAW10, 1 px/clk)
sd_instantiate_component -sd_name ${sd_name} -component_name {mipicsi2rxdecoderPF_C0} -instance_name {mipi_ip_0}
sd_create_pin_slices -sd_name ${sd_name} -pin_name {mipi_ip_0:TRAINING_DONE_I} -pin_slices {[0:0]}
sd_create_pin_slices -sd_name ${sd_name} -pin_name {mipi_ip_0:TRAINING_DONE_I} -pin_slices {[1:1]}
sd_mark_pins_unused -sd_name ${sd_name} -pin_names {mipi_ip_0:FRAME_VALID_VC0_O}
sd_mark_pins_unused -sd_name ${sd_name} -pin_names {mipi_ip_0:FRAME_VALID_VC1_O}
sd_mark_pins_unused -sd_name ${sd_name} -pin_names {mipi_ip_0:FRAME_VALID_VC2_O}
sd_mark_pins_unused -sd_name ${sd_name} -pin_names {mipi_ip_0:FRAME_VALID_VC3_O}
sd_mark_pins_unused -sd_name ${sd_name} -pin_names {mipi_ip_0:FRAME_START_O}
sd_mark_pins_unused -sd_name ${sd_name} -pin_names {mipi_ip_0:LINE_VALID_O}
sd_mark_pins_unused -sd_name ${sd_name} -pin_names {mipi_ip_0:LINE_START_O}
sd_mark_pins_unused -sd_name ${sd_name} -pin_names {mipi_ip_0:LINE_END_O}
sd_mark_pins_unused -sd_name ${sd_name} -pin_names {mipi_ip_0:DATA_PXL0_O}
sd_mark_pins_unused -sd_name ${sd_name} -pin_names {mipi_ip_0:VIRTUAL_CHANNEL_O}
# DATA_TYPE_O / WORD_COUNT_O: M2 pixel-validity taps -> top-level bus ports
# (no longer unused; they prove the decoder parses RAW10: expect 0x2B / 3240)
sd_mark_pins_unused -sd_name ${sd_name} -pin_names {mipi_ip_0:EBD_VALID_O}
sd_mark_pins_unused -sd_name ${sd_name} -pin_names {mipi_ip_0:ECC_ERROR_O}
sd_mark_pins_unused -sd_name ${sd_name} -pin_names {mipi_ip_0:CRC_ERROR_O}
sd_mark_pins_unused -sd_name ${sd_name} -pin_names {mipi_ip_0:TRAINING_DONE_O}
sd_mark_pins_unused -sd_name ${sd_name} -pin_names {mipi_ip_0:MIPI_INTERRUPT_O}
# AXI4-Lite tied off (M1: no CSR access; hard-port observation only).
# Inputs to GND; AXI outputs left unconnected (BIF pins cannot be marked unused).
sd_connect_pins_to_constant -sd_name ${sd_name} -pin_names {mipi_ip_0:AWVALID_I} -value {GND}
sd_connect_pins_to_constant -sd_name ${sd_name} -pin_names {mipi_ip_0:AWADDR_I} -value {GND}
sd_connect_pins_to_constant -sd_name ${sd_name} -pin_names {mipi_ip_0:WVALID_I} -value {GND}
sd_connect_pins_to_constant -sd_name ${sd_name} -pin_names {mipi_ip_0:WDATA_I} -value {GND}
sd_connect_pins_to_constant -sd_name ${sd_name} -pin_names {mipi_ip_0:BREADY_I} -value {GND}
sd_connect_pins_to_constant -sd_name ${sd_name} -pin_names {mipi_ip_0:ARVALID_I} -value {GND}
sd_connect_pins_to_constant -sd_name ${sd_name} -pin_names {mipi_ip_0:ARADDR_I} -value {GND}
sd_connect_pins_to_constant -sd_name ${sd_name} -pin_names {mipi_ip_0:RREADY_I} -value {GND}

# Add PF_CCC_C1_0 instance (parallel clock PLL: RX_CLK_G ~56.25 -> ~112.5 MHz)
sd_instantiate_component -sd_name ${sd_name} -component_name {PF_CCC_C1} -instance_name {PF_CCC_C1_0}

# Add CAM_IOD_0 instance (IOD + per-lane training wrapper, 2 lanes)
sd_instantiate_component -sd_name ${sd_name} -component_name {CAM_IOD_TIP_TOP} -instance_name {CAM_IOD_0}
sd_connect_pins_to_constant -sd_name ${sd_name} -pin_names {CAM_IOD_0:HS_IO_CLK_PAUSE} -value {GND}
sd_connect_pins_to_constant -sd_name ${sd_name} -pin_names {CAM_IOD_0:HS_SEL} -value {VCC}
# CLK_TRAIN_DONE/ERROR now feed cam_status[3]/[2] (M1 diagnostics, was unused)
# 6.0.0 decoder has no LP P-side inputs; the IOD's P-side LP outputs are unused
sd_mark_pins_unused -sd_name ${sd_name} -pin_names {CAM_IOD_0:L0_LP_DATA}
sd_mark_pins_unused -sd_name ${sd_name} -pin_names {CAM_IOD_0:L1_LP_DATA}

# Add CAMERA_STATUS instance (M1 first-light observation block)
sd_instantiate_hdl_core -sd_name ${sd_name} -hdl_core_name {camera_status} -instance_name {CAMERA_STATUS}

# Add scalar net connections
sd_create_scalar_net -sd_name ${sd_name} -net_name {DFN1_2_Q}
sd_connect_net_to_pins -sd_name ${sd_name} -net_name {DFN1_2_Q} -pin_names {"RESET_CAM_DEC:EXT_RST_N" "RESET_CAM_PIX:EXT_RST_N" "DFN1_2:Q" "mipi_ip_0:TRAINING_DONE_I[0:0]" "mipi_ip_0:TRAINING_DONE_I[1:1]" "CAMERA_STATUS:training_done" }

sd_connect_pins -sd_name ${sd_name} -pin_names {"ACLK_I" "mipi_ip_0:ACLK_I" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"AND2_0:A" "DFN1_0:Q" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"AND2_0:B" "RESET_CAM_DEC:PLL_LOCK" "RESET_CAM_PIX:PLL_LOCK" "DFN1_1:Q" "mipi_ip_0:CAM_PLL_LOCK_I" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"AND2_0:Y" "CAM_IOD_0:TRAINING_RESETN" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"ARESETN_I" "mipi_ip_0:ARESETN_I" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"ARST_N" "CAM_IOD_0:ARST_N" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"CAMERA_STATUS:cam_en" "cam_en" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"CAMERA_STATUS:frame_end" "mipi_ip_0:FRAME_END_O" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"mipi_ip_0:DATA_TYPE_O" "DATA_TYPE_OBS" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"mipi_ip_0:WORD_COUNT_O" "WORD_COUNT_OBS" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"CAMERA_STATUS:led_frame" "led_frame" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"CAMERA_STATUS:led_link" "led_link" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"CAMERA_STATUS:cam_link" "cam_link" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"CAMERA_STATUS:frame_toggle" "frame_toggle" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"MIPI_RX_CLK_N" "CAM_IOD_0:RX_CLK_N" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"MIPI_RX_CLK_P" "CAM_IOD_0:RX_CLK_P" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"RESET_CAM_DEC:CLK" "DFN1_2:CLK" "PF_CCC_C1_0:REF_CLK_0" "CAM_IOD_0:RX_CLK_G" "mipi_ip_0:CAM_CLOCK_I" "rxclk_obs" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"RESET_CAM_DEC:FABRIC_RESET_N" "mipi_ip_0:RESET_N_I" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"RESET_CAM_PIX:CLK" "DFN1_0:CLK" "DFN1_1:CLK" "PF_CCC_C1_0:OUT0_FABCLK_0" "mipi_ip_0:PIXEL_CLOCK_I" "CAMERA_STATUS:clk" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"RESET_CAM_PIX:FABRIC_RESET_N" "CAMERA_STATUS:rst_n" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"DFN1_0:D" "TRNG_RST_N" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"DFN1_1:D" "PF_CCC_C1_0:PLL_LOCK_0" "pll_lock_obs" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"DFN1_2:D" "CAM_IOD_0:training_done_o" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"clk_train_err" "CAM_IOD_0:CLK_TRAIN_ERROR" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"clk_train_done" "CAM_IOD_0:CLK_TRAIN_DONE" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"l1_train_done" "CAM_IOD_0:L1_TRAIN_DONE" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"l0_train_done" "CAM_IOD_0:L0_TRAIN_DONE" }

# Add bus net connections
sd_connect_pins -sd_name ${sd_name} -pin_names {"MIPI_RXD" "CAM_IOD_0:RXD" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"MIPI_RXD_N" "CAM_IOD_0:RXD_N" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"CAM_IOD_0:L0_RXD_DATA" "mipi_ip_0:L0_HS_DATA_I" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"CAM_IOD_0:L1_RXD_DATA" "mipi_ip_0:L1_HS_DATA_I" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"CAM_IOD_0:L0_LP_DATA_N" "mipi_ip_0:L0_LP_DATA_N_I" }
sd_connect_pins -sd_name ${sd_name} -pin_names {"CAM_IOD_0:L1_LP_DATA_N" "mipi_ip_0:L1_LP_DATA_N_I" }

# Re-enable auto promotion of pins of type 'pad'
auto_promote_pad_pins -promote_all 1
# Save the SmartDesign 
save_smartdesign -sd_name ${sd_name}
# Generate SmartDesign "IMX477_IF_TOP"
generate_component -component_name ${sd_name}