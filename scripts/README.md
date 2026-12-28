# scripts/ — build & flash

Reproducing a working bitstream takes three machines:

| Machine | Role |
|---|---|
| **Xeon** `tckemp@192.168.1.152` | runs Libero (builds) — `build_fpga.sh` |
| **ThinkPad** `tkemp@192.168.1.244` | Libero licence server (port 1702) + FlashPro5 — `flash_board.sh` |
| **Board** `root@192.168.1.233` | runs the design; verify with `devmem2` |

## Build (Xeon)

```bash
cd ~/fpga/src/polarfire-soc-discovery-kit-reference-design
mv MPFS_DISCOVERY MPFS_DISCOVERY_$(date +%H%M)   # force a fresh project (see below)
./scripts/build_fpga.sh all                      # ~25-40 min
```

The flow writes `MPFS_DISCOVERY.job` in the repo root. Copy it to the thinkpad:

```bash
scp MPFS_DISCOVERY.job tkemp@192.168.1.244:~/fpga/
```

## Flash (ThinkPad)

```bash
ssh tkemp@192.168.1.244 '~/fpga/src/polarfire-soc-discovery-kit-reference-design/scripts/flash_board.sh ~/fpga/MPFS_DISCOVERY.job'
# or copy the script over once; it needs no arguments if the job is ~/fpga/MPFS_DISCOVERY.job
```

Expect `PROGRAM PASSED`, then a reboot of the SoC. The fabric image is stored in
sNVM and auto-configured at every power-on, so the design persists.

## Verify (from Linux)

```bash
ssh root@192.168.1.233 'devmem2 0x60030000 w'   # 0xCAFEBABE = design loaded
ssh root@192.168.1.233 'devmem2 0x60020000 w'   # counter: +1 per second
ssh root@192.168.1.233 'devmem2 0x6002000C w'   # heartbeat: changes every read
```

## Two traps that cost two days

1. **The flow re-uses `MPFS_DISCOVERY/`.** `MPFS_DISCOVERY_KIT_REFERENCE_DESIGN.tcl`
   calls `open_project` when the directory exists, so edits to component Tcls and
   even to Verilog can be silently ignored. Always archive the old project and
   confirm the log says **"Creating a new project"**.
2. **New HDL must be registered in `script_support/hdl_source.tcl`**
   (`import_files -library work -hdl_source hdl/<file>.v`). Without it,
   `create_hdl_core` fails with the misleading message *"You must specify either
   the 'file' parameter…"*.

Positive check that a component is really in the build:
`grep -c debug_slave build_synth.log` (non-zero), or grep your own module name.

## Register map (slave2, `0x60020000`)

| Offset | Name | Access | Meaning |
|---|---|---|---|
| `0x00` | COUNTER | RO | reads as BASE + free-running count (+1/s on top of BASE) |
| `0x04` | BASE | RW | base offset; COUNTER reads as BASE + free-running |
| `0x08` | IRQ_STATUS | RO/W1C | 1 = increment pending since last clear; write 1 clears. Drives the IRQ output: MSS_INT_F2M[1] -> PLIC 119 |
| `0x0C` | HEARTBEAT | RO | free-running at the bus clock (liveness) |

Diagnostic slave (slave3, `0x60030000`–`0x60030fff`): every read returns `0xCAFEBABE`.

## Tests (no board needed)

```bash
cd script_support/hdl
iverilog -t null -Wall counter_axi_slave.v                       # lint
iverilog -o sim counter_axi_slave.v counter_axi_slave_tb.v && vvp sim        # 15 checks
iverilog -o bsim counter_axi_slave.v counter_axi_slave_burst_tb.v && vvp bsim # LEN=1 & LEN=3
```
