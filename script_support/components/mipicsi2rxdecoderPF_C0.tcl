# Exporting Component Description of mipicsi2rxdecoderPF_C0 to TCL
# Family: PolarFireSoC
# Part Number: MPFS095T-1FCSG325E
# Create and Configure the core component mipicsi2rxdecoderPF_C0
# MIPI CSI-2 RX decoder 6.0.0 — Milestone 1 configuration:
#   2-lane static (G_DYNAMIC_LANES_EN:0 -> G_NUM_LANES is the operative field;
#   G_MAX_LANES is ignored in static mode but still passed),
#   RAW8 (G_DATAWIDTH_MAX:8 — the 6.0.0 choice enumerating 6/7/8-bit support),
#   1 parallel pixel per clock (G_NUM_OF_PIXELS:1 -> PIXEL_CLOCK = pixel rate,
#   ~112.5 MHz for 2028x1080@50fps RAW8 over 2 lanes @ 450 Mbps/lane),
#   FIFO 12 (documented range 8-14; 12 is the default for 4K),
#   native parallel format (G_FORMAT:0 — the AXI4-Stream TDATA_O et al. ports
#   are pruned by the generator in this mode).
# NOTE: parameter IDs are the 6.0.0 XML names (G_*). The video kit's 5.1.0
# used g_DATAWIDTH/g_LANE_WIDTH/g_NO_OF_VC, which no longer exist in 6.0.0.
create_and_configure_core \
    -core_vlnv {Microchip:SolutionCore:mipicsi2rxdecoderPF:6.0.0} \
    -component_name {mipicsi2rxdecoderPF_C0} -params {\
"G_NUM_OF_PIXELS:1"  \
"G_INPUT_DATA_INVERT:0"  \
"G_FIFO_SIZE:12"  \
"G_DATAWIDTH_MAX:8"  \
"G_DYNAMIC_LANES_EN:0"  \
"G_MAX_LANES:2"  \
"G_NUM_LANES:2"  \
"G_FORMAT:0"   }
# Exporting Component Description of mipicsi2rxdecoderPF_C0 to TCL done