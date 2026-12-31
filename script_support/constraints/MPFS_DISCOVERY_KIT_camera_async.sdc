# ---------------------------------------------------------------------------
# MPFS_DISCOVERY_KIT_camera_async.sdc
#
# Clock-domain crossing declarations for the MIPI camera capture path (M3).
# Appended to the derived SDC by MPFS_DISCOVERY_KIT_REFERENCE_DESIGN.tcl right
# after derive_constraints_sdc (the derived file owns the clock definitions;
# this file only declares which of those clocks are NOT phase-related).
#
# The capture path spans three unrelated clock domains:
#   FIC_0_CLK / ACLK    125.000 MHz  PF_CCC_C0 OUT0    capture_packer, frame_writer,
#                                                       CAP_CDC read side (rclk)
#   byte clock Y_DIV     56.256 MHz  PF_CLK_DIV_FIFO/I_CDD   mipi_ip_0 CAM_CLOCK_I,
#                                                       PF_CCC_C1 reference
#   pixel clock         112.511 MHz  PF_CCC_C1 OUT0    decoder PIXEL_CLOCK_I,
#                                                       CAP_CDC write side (wclk)
#   (Y_DIV is the recovered MIPI byte clock; the pixel clock is Y_DIV x2)
#
# The crossings are synchronised in the RTL (capture_cdc_raw10: Gray-coded
# read/write pointers through 2-flop synchronisers each way).  Without this
# declaration SmartTime treats every FIC <-> camera path as a synchronous
# setup/hold check, which is what put the CAP_CDC wptr_gray / rptr_gray
# synchroniser flops and the CORERESET_0 -> DFN1_0 reset crossing on the
# violation list in the M3 reports.
# ---------------------------------------------------------------------------

set_clock_groups -name {camera_async} -asynchronous -group [ get_clocks { REF_CLK_50MHz CLOCKS_AND_RESETS_0/CCC_FIC_x_CLK/PF_CCC_C0_0/pll_inst_0/OUT0 CLOCKS_AND_RESETS_0/CCC_FIC_x_CLK/PF_CCC_C0_0/pll_inst_0/OUT1 CLOCKS_AND_RESETS_0/CCC_FIC_x_CLK/PF_CCC_C0_0/pll_inst_0/OUT2 CLOCKS_AND_RESETS_0/CCC_FIC_x_CLK/PF_CCC_C0_0/pll_inst_0/OUT3 } ] -group [ get_clocks { MIPI_RX_CLK_P OV5647_IF_TOP_0/CAM_IOD_0/PF_IOD_0/PF_CLK_DIV_FIFO/I_CDD/Y_DIV OV5647_IF_TOP_0/PF_CCC_C1_0/PF_CCC_C1_0/pll_inst_0/OUT0 } ]
