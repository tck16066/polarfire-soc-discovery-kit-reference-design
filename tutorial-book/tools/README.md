# tutorial-book/tools

## `gen_cookbook.py`

Regenerates `tutorial-book/ch15-cookbook.html` from the committed design files,
so the cookbook's "every line" tables always match the real line numbers.

```bash
# from the repo root
python3 tutorial-book/tools/gen_cookbook.py

# re-pin to the commit that contains the code being described:
python3 tutorial-book/tools/gen_cookbook.py --sha <code-commit>

# regenerate and sync the Mac working copy in one step:
python3 tutorial-book/tools/gen_cookbook.py --sha <code-commit> \
    --out ~/Desktop/fpga_book/ch15-cookbook.html
```

**Why it exists.** The chapter explains code line by line and links to
`blob/<sha>/<path>#Lx-Ly`. Hand-editing that is guaranteed to drift. The
generator reads:

| Table | Source file |
|---|---|
| counter RTL, ports | `script_support/hdl/counter_axi_slave.v` |
| debug slave | `script_support/hdl/debug_slave.v` |
| component wrappers | `script_support/components/COUNTER_AXI_SLAVE.tcl`, `DEBUG_SLAVE.tcl` |
| manifests | `script_support/hdl_source.tcl`, `MPFS_DISCOVERY_KIT_recursive.tcl` |
| integration excerpt | `script_support/components/FIC_0_PERIPHERALS.tcl` |
| address params | `script_support/components/FIC0_INITIATOR.tcl` |
| build/flash | `scripts/build_fpga.sh`, `scripts/flash_board.sh` |

The per-line explanations live in the `CN`/`DB`/`CT`/… dictionaries inside the
script. When the RTL or Tcl changes, update the notes for the affected lines in
the same commit, bump `DEFAULT_SHA` (or pass `--sha`), and add a change-log row
on the page.

**Verified:** running the script against commit `ac33d0b` reproduces the
committed `ch15-cookbook.html` byte-for-byte (sha256 match). If a regeneration
differs, either the code changed (expected — update the notes/SHA) or the
generator was edited without regenerating the page.
