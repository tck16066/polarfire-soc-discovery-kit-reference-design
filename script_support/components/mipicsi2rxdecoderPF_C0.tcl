# Exporting Component Description of mipicsi2rxdecoderPF_C0 to TCL
# Family: PolarFireSoC
# Part Number: MPFS095T-1FCSG325E
# Create and Configure the core component mipicsi2rxdecoderPF_C0
# MIPI CSI-2 RX decoder 6.0.0 — Milestone 2 configuration (OV5647 swap):
#   2-lane static (G_DYNAMIC_LANES_EN:0 -> G_NUM_LANES is the operative field;
#   G_MAX_LANES is ignored in static mode but still passed),
#   RAW10 (G_DATAWIDTH_MAX:10 — OV5647 FULL 2592x1944 emits RAW10 Bayer, DT 0x2B;
#   per the data-width addendum: RAW10 -> 10, RAW12 -> 16. M1 ran :8 for the IMX),
#   1 parallel pixel per clock (G_NUM_OF_PIXELS:1 -> PIXEL_CLOCK = pixel rate,
#   87.5 Mpx/s for 2592x1944@15.6fps RAW10 over 2 lanes @ 437.5 Mbps/lane),
#   FIFO 12 (documented range 8-14; 12 is the default for 4K),
#   AXI4-Stream output (G_FORMAT:1 — TDATA_O/TKEEP_O/TLAST_O/TUSER_O/TVALID_O
#   on PIXEL_CLOCK_I, source-synchronous, no TREADY; the native parallel
#   DATA_PXL0_O et al. are pruned by the generator in this mode). Feeds
#   capture_cdc_raw10 -> capture_packer -> frame_writer.
# NOTE: parameter IDs are the 6.0.0 XML names (G_*). The video kit's 5.1.0
# used g_DATAWIDTH/g_LANE_WIDTH/g_NO_OF_VC, which no longer exist in 6.0.0.
create_and_configure_core \
    -core_vlnv {Microchip:SolutionCore:mipicsi2rxdecoderPF:6.0.0} \
    -component_name {mipicsi2rxdecoderPF_C0} -params {\
"G_NUM_OF_PIXELS:1"  \
"G_INPUT_DATA_INVERT:0"  \
"G_FIFO_SIZE:12"  \
"G_DATAWIDTH_MAX:10"  \
"G_DYNAMIC_LANES_EN:0"  \
"G_MAX_LANES:2"  \
"G_NUM_LANES:2"  \
"G_FORMAT:1"   }
# Exporting Component Description of mipicsi2rxdecoderPF_C0 to TCL done