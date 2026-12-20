# Counter AXI Slave — Verilog Design Summary

**File:** `counter_axi_slave.v`  
**Target:** PolarFire SoC FIC0, slave2 @ 0x60020000  
**Clock:** 125 MHz (FIC_0_CLK from PF_CCC_C0.tcl)  
**Protocol:** Full AXI4 slave (5 channels, VALID/READY handshaking, single-beat INCR only)  
**Repo:** `tck16066/polarfire-soc-discovery-kit-reference-design`, branch `counter-peripheral`

## Register Map

| Offset | Name | Access | Description |
|--------|------|--------|-------------|
| 0x00 | COUNTER | RO | 32-bit counter, increments at 1 Hz |
| 0x04 | BASE | RW | 32-bit base value (stage 2: counter = COUNTER + BASE) |

## Key Design Decisions

### 1. Clock Divider (1 Hz from 125 MHz)
- 27-bit counter (`clk_div_counter`) counts 0 to 124,999,999
- Wraps at 125,000,000 → generates `tick_1hz` pulse
- 2^27 = 134,217,728 > 125,000,000, so 27 bits is sufficient

### 2. Counter Register
- Increments on each `tick_1hz` pulse
- Read-only from AXI perspective (writes to 0x00 return OKAY but are ignored)
- Reset: clears to 0 on ARESETn deassertion

### 3. Base Register (Stage 2 Placeholder)
- Stores writes to offset 0x04
- Currently does NOT affect the counter (stage 2 will make counter = COUNTER + BASE)
- Read/write accessible, byte-strobe (WSTRB) honored

### 4. Full AXI4 Protocol Implementation
- **Why full AXI4, not Lite:** the FIC0 interconnect exposes full AXI4 BIFs and Libero has no AXI4-Lite BIF definition. Full AXI4 matches 1:1 (44 signals) and connects with the same proven pattern as DMA_CONTROLLER/MSS_LSRAM.
- **Read address channel (AR):** Always ready; accepts single-beat INCR (LEN==0); latches ARID + ARADDR at handshake
- **Write address channel (AW):** Always ready; accepts single-beat INCR (LEN==0); latches AWID + AWADDR at handshake
- **Write data channel (W):** Always ready; WLAST required on the single beat; WSTRB applied byte-wise to base
- **Read data channel (R):** Two-stage pipeline: latch address, return data with RLAST=1 and echoed RID
- **Write response channel (B):** Returns after write-data accepted, with echoed BID
- **LEN > 0:** Rejected with SLVERR (register file has no burst semantics; Linux MMIO is always single-beat)
- **IGNORABLE signals** (LOCK/CACHE/PROT/QOS/REGION/USER): accepted, passed through (USER) or ignored

### 5. Address Decode
- Uses `ARADDR[7:0]` / `AWADDR[7:0]` for register offset (lower 8 bits)
- 0x00 → COUNTER
- 0x04 → BASE
- All other addresses → SLVERR (invalid address)

## Integration Plan

### SmartDesign Instantiation
```tcl
# In FIC_0_PERIPHERALS.tcl (actual: lines 223, 231, 232, 242)
sd_instantiate_hdl_core -sd_name ${sd_name} \
    -hdl_core_name {counter_axi_slave} \
    -instance_name {COUNTER_AXI_SLAVE}

# Clock and reset — fanned out on the shared ACLK / ARESETN nets with the
# other components (DMA_CONTROLLER, DMA_INITIATOR, FIC0_INITIATOR, MSS_LSRAM,
# DEBUG_SLAVE):
#   ... "COUNTER_AXI_SLAVE:ACLK" ...          (line 231)
#   ... "COUNTER_AXI_SLAVE:ARESETn" ...       (line 232)

# Connect the AXI slave BIF to FIC0_INITIATOR slave2 (full AXI4, 1:1 BIF match)
sd_connect_pins -sd_name ${sd_name} -pin_names {"FIC0_INITIATOR:AXI4mslave2" "COUNTER_AXI_SLAVE:AXI4SLAVE" }
```

### Address Assignment
- Slave2 range: 0x60020000–0x60020470 (aperture 0x470, already configured in FIC0_INITIATOR.tcl as `SLAVE2_START_ADDR`/`SLAVE2_END_ADDR`)
- Device tree node: `tkemp-counter@60020000` under `fabric-bus@40000000`
- Aperture: **0x470** — the window the crossbar routes to slave2. The register footprint is far smaller (~0x10). Do not claim 0x1000: addresses past 0x60020470 decode to the interconnect's internal DERR slave (DECERR).

### Device Tree Node
```dts
tkemp-counter@60020000 {
    compatible = "tkemp,counter";
    reg = <0x0 0x60020000 0x0 0x470>;
    status = "okay";
};
```
The parent `fabric-bus@40000000` is `#address-cells = <2>`, `#size-cells = <2>`, so `reg` is four cells. Applied as a runtime overlay: `target-path = "/fabric-bus@40000000";` (the bus has no label) — see ch07 "Compiling the overlay".

## Linux Driver Interface

### Platform Driver Match
```c
static const struct of_device_id counter_of_match[] = {
    { .compatible = "tkemp,counter" },
    { /* end */ }
};
```

### Register Access
```c
#define COUNTER_REG  0x00
#define BASE_REG     0x04

void __iomem *regs = devm_platform_ioremap_resource(pdev, 0);
u32 counter = readl(regs + COUNTER_REG);
writel(42, regs + BASE_REG);
```

### Expected Behavior
- `readl(regs + 0x00)` returns incrementing counter (1 Hz)
- `writel(x, regs + 0x04)` stores base value (stage 2: counter += base)
- Writes to 0x00 (COUNTER) are ignored but return OKAY
- Reads/writes to invalid offsets return SLVERR

## Build Integration

### Import into Libero
```bash
# In hdl_source.tcl
import_files -library work -hdl_source hdl/counter_axi_slave.v
```

### Component Wrapping
Option 1 (GUI): "Create SmartDesign Component" → point at `counter_axi_slave.v`  
Option 2 (Tcl): Write `COUNTER_AXI_SLAVE.tcl` with `create_and_configure_core` declaration

### Build Command
```bash
libero script:MPFS_DISCOVERY_KIT_REFERENCE_DESIGN.tcl \
    script_args:SYNTHESIZE+PLACEROUTE+GENERATE_PROGRAMMING_DATA \
    logfile:build.log
```

## Next Steps

1. **Review Verilog** — user reviews at "what does this do" level
2. **SmartDesign integration** — instantiate in FIC_0_PERIPHERALS, wire to slave2
3. **Build** — synthesize → place-and-route → bitstream
4. **Device tree** — done as a runtime overlay: `tkemp-counter@60020000` under `fabric-bus@40000000` (ch07 "Compiling the overlay")
5. **Platform driver** — probe(), ioremap(), readl() to verify counter increments
6. **Stage 2** — make counter = COUNTER + BASE (writable base register)
7. **Stage 3** — DIP-switch-gated writes (hardware-enforced write protection)

## Verification Checklist

- [x] Verilog syntax check — **PASSED** (iverilog -t null -Wall, exit 0; thinkpad Dec 6, **Xeon Dec 10**)
- [x] Simulation testbench — **PASSED** (iverilog, **7/7 tests**: reset, base write/read 0xDEADBEEF, counter write-ignored, invalid-address SLVERR, ID echo + RLAST, byte strobes, counter stability; **Xeon Dec 10, full AXI4**)
- [x] Yosys synthesis — **PASSED** (0 problems, exit 0; **Xeon Dec 10** — yosys 0.63, 563 cells, 245 port bits)
- [x] Committed to repo — `41623cf` on `counter-peripheral`, pushed to fork
- [x] SmartDesign instantiation succeeds — `COUNTER_AXI_SLAVE` in `FIC_0_PERIPHERALS.tcl` (line 223), wired to `AXI4mslave2` (line 242)
- [x] Synthesis completes without errors — 129 LUTs + 144 DFFs
- [x] Place-and-route meets timing at 125 MHz
- [x] Bitstream generates successfully
- [x] Board boots with new bitstream
- [x] Device tree shows the node — applied as an overlay: `/fabric-bus@40000000/tkemp-counter@60020000`, `compatible = "tkemp,counter"` (verified Dec 19)
- [x] `/sys/bus/platform/devices/60020000.tkemp-counter` exists (verified Dec 19; unbound)
- [ ] Platform driver binds (probe() runs) — no platform driver matching `"tkemp,counter"` exists yet
- [x] Counter read returns incrementing value — verified on silicon via `devmem2` at `0x60020000`
- [x] Counter increments at ~1 Hz — verified over reads

## Toolchain (thinkpad, not the Mac)

All build/sim tooling lives on the thinkpad (192.168.1.244):
- `iverilog`, `verilator`, `yosys` at `/usr/bin/` — fast syntax-check and simulation
- Libero SoC 2026.1 at `/usr/local/microchip/Libero_SoC_2026.1/Libero_SoC` — full vendor build (ModelSim, QuestaSim, Synplify Pro bundled)

Workflow: iterate with iverilog/verilator on the thinkpad, run full Libero build when ready to flash.