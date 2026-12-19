#!/bin/bash
# Headless Libero build for the counter design (three stages).
#
# Runs on the build machine (Xeon). Licence comes from the thinkpad licence server.
# Each stage is a separate Libero invocation, matching how the flow was developed:
#
#   synth : Verilog -> gate-level netlist   (~5 min, mostly parallel)
#   pnr   : netlist -> placed+routed design (~14 min, serial maze routing)
#   fpe   : HSS_UPDATE + EXPORT_FPE         (~17 min) -> MPFS_DISCOVERY.job
#
# Usage:  ./scripts/build_fpga.sh [synth|pnr|fpe|all]
#
# IMPORTANT: the reference-design Tcl re-uses an existing ./MPFS_DISCOVERY project
# directory if present, so edits to component Tcls may not be picked up. For a
# trustworthy build, archive the old project first:
#
#   mv MPFS_DISCOVERY MPFS_DISCOVERY_$(date +%H%M)
#
# and check the log contains "Creating a new project". Then verify your module is
# really in the build:  grep -c debug_slave build_synth.log   (expect > 0)
set -u
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_DIR" || exit 1

export LM_LICENSE_FILE="${LM_LICENSE_FILE:-1702@tkemp-ThinkPad-T450s}"
LIBERO="${LIBERO:-$HOME/microchip/Libero_SoC_2026.1/Libero_SoC/Designer/bin64/libero}"
TCL="${PROJECT_TCL:-MPFS_DISCOVERY_KIT_REFERENCE_DESIGN.tcl}"
STAGE="${1:-all}"

if [ ! -x "$LIBERO" ]; then
    echo "Libero not found at $LIBERO (override with LIBERO=...)" >&2
    exit 1
fi

run_stage() {
    local args="$1" log="$2"
    echo "=== $args START $(date) ==="
    xvfb-run -a "$LIBERO" script:"$TCL" SCRIPT_ARGS:"$args" logfile:"$log"
    echo "=== $args END rc=$? $(date) ==="
}

echo "Repo:   $REPO_DIR"
echo "Libero: $LIBERO"
if [ -d MPFS_DISCOVERY ]; then
    echo "NOTE:   existing MPFS_DISCOVERY/ will be re-used (stale-project risk)."
fi

case "$STAGE" in
    synth) run_stage SYNTHESIZE build_synth.log ;;
    pnr)   run_stage PLACEROUTE build_pnr.log ;;
    fpe)   run_stage HSS_UPDATE+EXPORT_FPE build_fpe.log ;;
    all)
        run_stage SYNTHESIZE          build_synth.log
        run_stage PLACEROUTE          build_pnr.log
        run_stage HSS_UPDATE+EXPORT_FPE build_fpe.log
        ls -la --time-style=+%H:%M:%S MPFS_DISCOVERY.job 2>/dev/null
        ;;
    *) echo "usage: $0 [synth|pnr|fpe|all]" >&2; exit 2 ;;
esac
