#!/bin/bash
# Flash a Libero FPE .job to the MPFS Discovery Kit via FlashPro5.
#
# Run this ON THE THINKPAD: it owns the FlashPro5 and the Libero licence server.
# The job (containing FABRIC + SNVM) is written over JTAG; the SoC resets during
# programming, boots, and the system controller configures the fabric from sNVM.
# Expect the board to reboot and SSH to drop for ~60-90 s.
#
# Usage:  ./scripts/flash_board.sh [/path/to/MPFS_DISCOVERY.job]
set -u
JOB="${1:-$HOME/fpga/MPFS_DISCOVERY.job}"
LIBERO_BIN="${LIBERO_BIN:-/usr/local/microchip/Libero_SoC_2026.1/Libero_SoC/Designer/bin64}"
FPE_TCL="${FPE_TCL:-/usr/local/microchip/Libero_SoC_2026.1/SmartHLS/SmartHLS/examples/scripts/libero/FPExpress_program.tcl}"
WORKDIR="${WORKDIR:-$HOME/fpga/fpe_proj}"
LOG="${LOG:-${JOB%.job}_fpe.log}"
export LM_LICENSE_FILE="${LM_LICENSE_FILE:-1702@localhost}"

if [ ! -f "$JOB" ];  then echo "job not found: $JOB" >&2; exit 1; fi
if [ ! -f "$FPE_TCL" ]; then echo "FPExpress script not found: $FPE_TCL" >&2; exit 1; fi

rm -rf "$WORKDIR"; mkdir -p "$WORKDIR"
echo "Flashing $JOB"
xvfb-run -a "$LIBERO_BIN/FPExpress" \
    script:"$FPE_TCL" \
    "script_args:$JOB 0 $WORKDIR MPFS095T" \
    logfile:"$LOG"

if grep -q "PROGRAM PASSED" "$LOG"; then
    echo "FLASH OK (see $LOG)"
else
    echo "FLASH FAILED — see $LOG" >&2
    exit 1
fi
