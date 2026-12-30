# MIPI_TRAINING_LITE_C0 - per-lane D-PHY training core (identical to the
# video-kit component; AUTO_RE_TRAINING:1 drives TAP_DELAYS_I / VALID_WIN_LEN_I
# / FALSE_FLG_THRESHOLD_I usage, which CAM_IOD_TIP_TOP ties to constants).
# Exporting Component Description of MIPI_TRAINING_LITE_C0 to TCL
# Family: PolarFireSoC
# Part Number: MPFS095T-1FCSG325E
# Create and Configure the core component MIPI_TRAINING_LITE_C0
create_and_configure_core -core_vlnv {Microchip:SolutionCore:MIPI_TRAINING_LITE:1.0.0} -component_name {MIPI_TRAINING_LITE_C0} -params {\
"AUTO_RE_TRAINING:1"   }
# Exporting Component Description of MIPI_TRAINING_LITE_C0 to TCL done
