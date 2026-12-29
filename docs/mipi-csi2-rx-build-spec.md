# MIPI CSI-2 Camera Capture — Fabric Build Spec

**Branch:** `mipi-csi2-rx` (off `counter-peripheral`)
**Status:** spec — no RTL yet
**Date:** 2026-12-29
**Target:** Raspberry Pi HQ Camera (Sony IMX477) → J11 MIPI RX → CSI-2 decode → DDR capture → Linux-readable frames

---

## 1. Goal & definition of done

Bring up the RPi HQ Camera on the Discovery Kit's J11 MIPI RX connector (underside).

- **Milestone 0 — hardware probe (this branch):** `camera_probe` (sim-verified,
  §9 step 0) answers the power / CAM_EN / SCCB questions with no multimeter and
  no decoder IP.
- **Milestone 1 — "enumerates":** decoder CSRs prove the camera is alive and streaming:
  MIPI clock status = 1, FRAME_END interrupt firing, data type = RAW8 (0x2A),
  word count = 1920 (1080p RAW8 line).
- **Milestone 2 — "works":** one full RAW8 frame captured into DDR, readable from
  Linux, non-trivial pixel histogram, convertible to a viewable image.

This spec covers the **fabric side only** (Libero design + constraints + bring-up
sequence). Kernel/V4L2/DT work is listed as follow-ups (§10).

Sources: MIPI CSI-2 RX Decoder IP UG (DS50003472 Rev E, 11/2026, core v6.0) and
PolarFire SoC Discovery Kit UG (DS50003630E Rev E), plus on-board inspection
2026-12-29. Key citations inline.

## 2. Hardware baseline (verified)

### 2.1 Board & camera

| Item | Value |
|---|---|
| Board | PolarFire SoC Discovery Kit, MPFS095T-1FCSG325E |
| Camera | Raspberry Pi HQ Camera V1.0, Sony IMX477, 2 data lanes + clock, SCCB control, 3.3 V supply |
| Connector | J11 "Raspberry Pi MIPI RX" (underside), 15-pin, RPi-camera-compatible |
| Current fabric | counter design only (tkemp-counter @ 0x60020000) — no MIPI path exists |
| Current kernel | 6.18.17 Microchip distro: V4L2 core modules only; no sensor/CSI-host drivers; no camera DT nodes; no /dev/video* |

### 2.2 J11 pinout (kit UG Appendix B Table 7-5 + bottom silkscreen)

| Pin | FPGA ball | Signal (inferred — see caveat) | Bank (inferred) | Notes |
|---|---|---|---|---|
| 1 | GND | — | — | |
| 2 | B11 | RX_N0 or RX_P0 | Bank 1 (VDDI1_5) | diff pair w/ pin 3 |
| 3 | C11 | RX_P0 or RX_N0 | Bank 1 | diff pair w/ pin 2 |
| 4 | GND | — | — | |
| 5 | A10 | RX_N1 or RX_P1 | Bank 1 | diff pair w/ pin 6 |
| 6 | B10 | RX_P1 or RX_N1 | Bank 1 | diff pair w/ pin 5 |
| 7 | GND | — | — | |
| 8 | B12 | RX_CKN or RX_CKP | Bank 1 | diff pair w/ pin 9 (clock) |
| 9 | A12 | RX_CKP or RX_CKN | Bank 1 | diff pair w/ pin 8 |
| 10 | GND | — | — | |
| 11 | Y14 | CAM_EN | Bank 0 (HSIO, 1.8 V) | camera enable — fabric must drive |
| 12 | Y17 | CAM_GPIO | Bank 0 | spare GPIO (HQ cam has GPO/FSTROBE/XVS test pads) |
| 13 | T21 | I2C_SCL | Bank 0 | SCCB clock, open-drain |
| 14 | T20 | I2C_SDA | Bank 0 | SCCB data, open-drain |
| 15 | 3.3 V | camera power | — | meter-check (§9 step 0) |

**Caveats (resolve before locking constraints, §11):**
- Pin↔ball is verbatim from kit UG Table 7-5. Signal↔ball assignment for pins
  2–14 is inferred from bottom-silkscreen text order — **confirm vs board
  schematic** (kit documentation package), especially pair polarity and which
  of Y14/Y17/T21/T20 is which control signal.
- Ball→bank mapping inferred from UG pin tables (LED T18 = Bank 0 per Table
  3-1; RPi-header A/B-row balls = Bank 1 per §3.4.1). Confirm vs PPAT.

### 2.3 Jumper requirement — J45/J46 (kit UG §2.2.1)

- **J45** (VDDI1_5, Banks 1+5): pins 1-2 = 3.3 V ("RPi GPIO and mikroBUS",
  **board default**); pins 2-3 = 2.5 V ("**MIPI RX and Ethernet** operation").
- **J46** (VDDAUX1) must match J45 (if VDDI1_5 = 2.5 V, VDDAUX1 = 2.5 V).
- Side effect: the same rail feeds the RPi 40-pin header and mikroBUS — MIPI use
  drops those to 2.5 V logic. Acceptable for bring-up (nothing else connected).
- **Action:** move J45 + J46 to 2.5 V before first MIPI power-up.

### 2.4 Camera SCCB is on fabric, not MSS I2C

J11's I2C_SCL/SDA land on Bank 0 fabric balls — **not** on either MSS I2C
controller. On-board `i2cdetect` on both MSS buses returns an identical all-ACK
ghost pattern (pins unmuxed/floating) and will never see the camera. Sensor init
must go through a fabric I2C master (or GPIO bit-bang) on the J11 balls.
Bank 0 is fixed 1.8 V, matching the RPi camera's 1.8 V SCCB levels.

### 2.5 IMX477 is silent until programmed

The sensor emits nothing on the CSI-2 lanes until configured via SCCB (no
mainline V4L2 driver exists for IMX477 — the board's 6.18 kernel lists imx219
etc. but not imx477). A perfect fabric design alone shows a dead link; §8 covers
the init prerequisite.

## 3. IP stack (Libero)

Per DS50003472 §3/§6.4, the RX Decoder IP is the decode engine only. The
complete solution (UG Figure 6-3 reference integration):

| Block | Role | Notes |
|---|---|---|
| PolarFire IOD RX Generic Interface | D-PHY receiver: deserializes lane/clock pairs to per-lane 8-bit bytes + recovered byte clock (CAM_CLOCK_I) | Catalog core — confirm exact name/availability during IP catalog update (Fig 6-3 shows `PF.JCD.GENERIC.RX`-style instances) |
| Fabric PLL (CCC) | Recovers/derives PIXEL_CLOCK_I from byte clock; PLL_LOCK feeds reset gating | Configure per §5 clock formulas |
| Training Lite ×2 | Per-data-lane clock-and-data training; drives TRAINING_DONE_I[k] | One instance per data lane (UG §6.4: 4-lane → 4 instances; here 2) |
| CoreReset_PF | Synchronized resets for D-PHY/Training block + fabric-domain reset to decoder | |
| **MIPI CSI-2 RX Decoder v6.0** | Decode: SoT sync (0xB8), lane de-merge, packet header ECC, CRC-16, byte→pixel, AXI4-Stream/Native out, AXI4-Lite CSR, interrupt aggregation | **Free in encrypted form** (DS50003472 summary); Libero v12.0+ (we have 2026.1); install via IP catalog update |
| AXI4-Lite bridge | Decoder CSR + capture-core CSR onto SoC fabric bus | Address map §6.3 |
| Capture core (custom RTL) | AXI-Stream → DDR frame writer | §6.1 — **no TREADY on decoder stream out** |
| I2C master (COREI2C 7.2.101) | SCCB master for sensor init on J11 balls | Download infra already in reference Tcl (`Actel:DirectCore:COREI2C:7.2.101`, I2C_LOOPBACK variant); constrain IO to J11 I2C balls; alternative: GPIO bit-bang for first bring-up |
| GPIO (2 outs) | CAM_EN (drive high = camera enable/power), CAM_GPIO (spare) | Could reach Bank 0 directly or via a small GPIO core |

**Utilization (DS50003472 §7, 4-lane static reference numbers):** width-8 =
2373 LUT/1654 DFF + 12 LSRAM; width-10 = 2555/1662 + 12; width-16 = 3206/1718
+ 13. A 2-lane static build is smaller. Fits the ~95K-LE MPFS095T alongside the
counter design with room for the capture path.

## 4. Decoder configurator settings (recommended start)

Target mode: **1920×1080@60, RAW8, 2 lanes** — matches Microchip's tested
IMX477 configuration (DS50003472 Table 2-1, O50T board row).

| Parameter | Value | Rationale |
|---|---|---|
| Dynamic lanes enable | 0 (static) | J11 has 2 data lanes; static = lowest utilization. Revisit dynamic (runtime 1/2/4/8) later |
| Number of lanes | 2 | Matches J11 wiring + tested config |
| Video format | 1 (AXI4-Stream) | Capture path needs the stream; Native framing kept available for debug |
| Maximum pixel data width | 16 | RAW8 fits in 8; 16 gives headroom for RAW10/12 (HQ cam's other modes) at modest LUT cost. Width 10 suffices if only RAW8/10 ever needed |
| Number of parallel pixels | 4 | Default; PIXEL_CLOCK = pixel_rate/4 |
| FIFO size | 12 (4096 B) | ≥ one 1920 B RAW8 line (N=11/2048 B is the minimum); keep default |
| Input data invert | 0 | Standard MSB-first |

## 5. Clocking, reset, constraints (DS50003472 §6.5–6.7)

Formulas:

```
MIPI_bit_clk  = data_rate_per_lane / 4
CAM_CLOCK_I   = MIPI_bit_clk / 2                      (from IOD RX)
PIXEL_CLOCK_I = CAM_CLOCK_I × lanes × 8 / (bpp × pixels_per_clock)   (from PLL)
```

Worked example — 1080p60 RAW8, 2 lanes, 4 pixels/clock (pixel rate ≈ 148.5
Mpix/s incl. blanking):

```
total data rate = 148.5 × 8        = 1188 Mbps
per lane        = 1188 / 2         = 594 Mbps
MIPI_bit_clk    = 594 / 4          = 148.5 MHz
CAM_CLOCK_I     = 148.5 / 2        = 74.25 MHz
PIXEL_CLOCK_I   = (74.25×2×8)/(8×4) = 37.125 MHz  (= 148.5/4 ✓)
```

**Caveat:** actual lane rate depends on the sensor's programmed timing/blanking
— recompute PLL + the LP-HS register from the real mode and cross-check against
CSR 0x30 (clock status) and 0x58 (word count) after bring-up.

- **LP-HS transition cycles (CSR 0x34):** SW must program per data rate before
  enabling the IP (UG §8.14). For ~594 Mbps/lane, interpolate Table 8-2
  (500 Mbps → 0x0B, 800 Mbps → 0x10): start ≈ **0x0E (14 cycles)**; adjust if
  SOT errors (INT_STATUS bit 2) appear.
- **Resets:** RESET_N_I (video path; IP re-syncs per domain internally),
  ARESETN_I (CSR, sync to ACLK_I). **TRAINING_DONE_O → reset gate for downstream
  capture logic** (UG: hold downstream in reset until training completes).
- **SDC:** clock-group CAM_CLOCK_I / PIXEL_CLOCK_I / ACLK_I (UG §6.7); the IP
  handles internal CDCs.
- **Reference clock:** 50 MHz oscillator @ R18 (Bank 0) for fabric logic/ACLK;
  pixel clock comes from the PLL on the recovered byte clock — not from R18.

## 6. Capture path & address map

### 6.1 AXI-Stream → DDR (no TREADY!)

The decoder's AXI4-Stream Initiator has **no TREADY back-pressure** — it is
source-synchronous and expects a continuously-ready sink (UG §5.2.3 note).
Design rule: small elastic FIFO → frame writer that never back-pressures the
stream. DDR bandwidth is a non-issue: 1080p60 RAW8 ≈ 119 MB/s vs GB/s-class
DDR4 capacity.

Capture core (custom RTL, small): receives TDATA/TVALID/TLAST/TUSER[0]=SOF;
writes lines into a frame buffer; double-buffered (flip on frame boundary);
CSRs: base address, frame select, capture enable, frame-complete status/IRQ.
Alternative: COREAXI4DMACONTROLLER (already in the vault, used by the reference
design's DMA) in stream-to-memory mode if it fits — the custom writer is
simpler for a single always-on stream.

### 6.2 DDR target — UNRESOLVED, verify before locking

The DT already carries three reserved udmabuf regions (32 MB each):
`buffer@88000000` ("ddr-c0"), `buffer@c8000000` ("ddr-nc0"),
`buffer@d8000000` ("ddr-nc-wcb0"). On-board check 2026-12-29 (/proc/iomem):

- `buffer@88000000` — **absent from /proc/iomem** (not visibly backed by RAM);
- `buffer@c8000000` — inside Reserved range 0xc4000000–0xc9ffffff (96 MB);
- System RAM appears as fragments: 0x80000000–0x83ffffff, 0x8a000000–0x91ffffff,
  plus an odd high region 0x1022000000–0x103fbfffff (~476 MB) — DT DDR topology
  is not self-consistent.

**Action:** resolve the DDR/reserved-memory topology in meta-tkemp DT before
locking the capture base. Interim rule: pick a ≥4 MB carve-out inside a range
/proc/iomem confirms (e.g., within 0x8a000000–0x91ffffff), or confirm what
actually decodes 0xc4000000–0xc9ffffff. Do not assume the udmabuf regions are
DDR-backed just because the driver "installed."

### 6.3 Proposed fabric-bus address map (no collisions)

Existing: uio @ 0x60000000, dma-controller @ 0x60010000, tkemp-counter @
0x60020000. Proposed:

| Address | Block |
|---|---|
| 0x60030000 | MIPI CSI-2 RX Decoder CSR (AXI4-Lite; map per DS50003472 §8) |
| 0x60040000 | Capture/frame-writer CSR (AXI4-Lite) |
| 0x60050000 | Camera control: CAM_EN, CAM_GPIO, status (or fold into capture core) |
| (existing) | Fabric I2C @ 0x40000200 appears in DT — confirm its role in the current design before reusing or reassigning for SCCB |

Counter design coexists (no address collision) — keep it in the bitstream for
bring-up convenience (known-good IRQ/poll pattern to copy).

### 6.4 Interrupts

MIPI_INTERRUPT_O → fabric interrupt controller → SoC. Frame-end IRQ drives
capture completion (counter's IRQ_STATUS @ 0x08 W1C pattern is the in-repo
template). Polling CSRs is an acceptable fallback for first light.

## 7. Pin constraints summary (Libero I/O editor / PDC)

- **Bank 1 (VDDI1_5 → 2.5 V via J45/J46):** the three diff pairs — B11/C11,
  A10/B10, B12/A12 — to the IOD RX Generic Interface (D-PHY IO + Training Lite
  deskew). Confirm pair polarity vs schematic.
- **Bank 0 (HSIO, fixed 1.8 V):** Y14, Y17, T21, T20 — CAM_EN, CAM_GPIO,
  I2C_SCL, I2C_SDA. I2C lines open-drain with pull-ups (verify pull-up presence
  and voltage — camera side vs board side; add external 1.8 V pull-ups if
  absent).
- **Clocks:** 50 MHz osc @ R18 (Bank 0) → fabric logic/ACLK; PLL from recovered
  byte clock → PIXEL_CLOCK_I.
- **SDC:** clock groups per §5.

## 8. IMX477 sensor init (bring-up prerequisite)

- SCCB address **0x1a**. Target mode: **1920×1080@60, RAW8 (DT 0x2A), 2 lanes**
  (= Microchip's tested O50T configuration).
- No mainline V4L2 driver. Options, in order of preference:
  1. **Fabric I2C master (COREI2C)** constrained to the J11 I2C balls, driven
     from a small userspace tool (or Linux i2c adapter if the fabric I2C core
     gets a driver binding — the DT already shows 40000200.i2c; confirm what
     it is and whether it's live in the current bitstream).
  2. **GPIO bit-bang** on the two Bank 0 pins — zero IP dependency; init is a
     one-shot register-write sequence, speed irrelevant. Good first-light path.
- Init content: mode/timing registers for 1080p60, CSI-2 lane count = 2, data
  type RAW8, stream enable. Source the register list from vendor SDK
  (RPi HQ Camera / Arducam) or sensor docs; cross-check against RPi libcamera
  tuning data if needed.
- Sequence: **CAM_EN high → wait for rail → SCCB init → stream on → enable RX
  decoder (CSR 0x04 bit 0) + program 0x34.**

## 9. Bring-up & verification sequence

0. **Hardware probe (no multimeter required):** J45 + J46 → 2.5 V (pins 2-3);
   seat camera. Flash this branch's `camera_probe` bitstream
   (`script_support/hdl/camera_probe.v`; testbench `camera_probe_tb.v`,
   iverilog, all 3 scenarios PASS): drives CAM_EN, bit-bangs SCCB at 0x1A
   twice (EN=1 then EN=0), latches results to LED1/LED2:
   - LED1 only → CAM_EN gates camera power (pin 15 switched rail)
   - both     → CAM_EN does not gate power
   - neither  → no power or SCCB physical-layer issue → check FFC seating,
     J45/J46 shunts (visual), then address-sweep fallback (§8).
   Restart pushbutton T19 (active low) re-runs without reflashing.
1. **Build:** Libero 2026.1 headless on Xeon (license from thinkpad:1702).
   IP catalog update → install MIPI CSI-2 RX Decoder; confirm IOD RX / Training
   Lite availability. Integrate per repo path: `script_support/hdl/` →
   `hdl_source.tcl` → `components/` → `FIC_0_PERIPHERALS.tcl` →
   `scripts/build_fpga.sh`; flash via thinkpad FlashPro5 (`scripts/flash_board.sh`).
2. **Linux smoke:** new CSR slaves appear on the fabric bus; read IP_VER @
   0x60030000 → expect **0x00600000** (v6.0).
3. Drive **CAM_EN high** (capture-core GPIO reg or GPIO core).
4. **SCCB-init the IMX477** (§8); stream on.
5. **Read decoder CSRs — the "enumerates" answer:**
   - 0x30 MIPI clock status = 1 → HS clock/PLL lock → **camera alive & streaming**
   - 0x28 INT_STATUS bit 0 (FRAME_END) setting → **frames arriving**
     (enable via 0x2C; bits: 0 FRAME_END, 1 LANES CONFIG ERR, 2 SOT ERR,
     3 IOD TRAINING FAIL, 4 ECC ERR, 5 CRC ERR, 6 UNSUPPORTED DATA FORMAT)
   - 0x5C data type = **0x2A** (RAW8); 0x58 word count = **1920**
   - SOT/lane errors → adjust 0x34 LP-HS window / lane config (0x08)
6. **Capture:** enable frame writer → one frame to the confirmed DDR base →
   read back from Linux (devmem/UIO/udmabuf) → histogram check → RAW8 Bayer →
   PNG for eyes.
7. Milestone 1 = step 5 clean; Milestone 2 = step 6 produces a real image.

## 10. Follow-ups (out of scope for this branch)

- meta-tkemp: V4L2 subdev driver for IMX477 + V4L2 host driver for the capture
  core (or UIO/chardev + udmabuf first, mirroring the tkemp-counter pattern).
- DT: camera/CSI nodes, pinctrl for Bank 0 I2C/GPIO, interrupt wiring, and a
  corrected/reserved DDR carve-out (§6.2).
- Optional: dynamic lane config (runtime 1/2/4), RAW10 high-res modes, HQ-cam
  FSTROBE/XVS strobe sync via CAM_GPIO.

## 11. Risks & open items

1. **Signal↔ball assignment** for J11 pins 2–14 inferred from silkscreen order —
   confirm vs schematic before locking PDC (§2.2 caveat).
2. **Ball→bank mapping** inferred from UG pin tables — confirm vs PPAT.
3. **IOD RX / Training Lite catalog availability** in Libero 2026.1 — confirm
   during IP catalog update; DS50003472 Fig 6-3 is the reference integration.
4. **J11 I2C pull-ups** — presence/voltage unknown. Probe PDC enables internal
   weak pull-ups on SCL/SDA (adequate for slow SCCB); a probe pass therefore
   does not prove external pull-ups exist. Keep open until the final build's
   I2C master is validated.
5. **CAM_EN semantics** (enable vs power switch) — resolved empirically by the
   camera_probe two-trial run (§9 step 0); no multimeter required.
6. **Discovery Kit is not a Microchip-tested platform** for this IP (tested:
   Video Kit MPF300T, MPFS250TS Video Kit, Sensor Bridge MPF200, O50T custom).
   J11 was designed by Microchip for RPi cameras and the J45 note explicitly
   ties MIPI RX to the 2.5 V setting, so pin/bank selection is presumed
   compatible — first synth/P&R is the real test.
7. **IMX477 mode timing** (blanking) affects PLL + LP-HS values — compute from
   the programmed sensor's actual timing; verify via CSR 0x30/0x58 + SOT-error
   monitoring.
8. **AXI-Stream no-TREADY** — capture path must never back-pressure (§6.1).
9. **DDR carve-out unresolved** (§6.2) — blocks Milestone 2, not Milestone 1.
10. **Resource headroom** — 2-lane decoder + capture + DDR master should fit
    ~95K LE alongside the counter; confirm post-synthesis.

## 12. References

- **DS50003472 Rev E (11/2026)** — MIPI CSI-2 RX Decoder IP UG, core v6.0:
  §2 tested sources (IMX477 2-lane RAW8 1080p60), §3 architecture, §5.1
  configurator, §5.2.3 stream ports (no TREADY), §6.4 integration, §6.5
  clocking, §6.7 constraints, §7 utilization, §8 register map.
  Free in encrypted form; Libero v12.0+; IP catalog install.
- **DS50003630E Rev E** — Discovery Kit UG: App B Table 7-5 (J11 pinout),
  §2.2.1 J45/J46, Table 2-4 bank voltages, §3.4 expansion interfaces.
- On-board inspection 2026-12-29: no /dev/video*, kernel config (no sensor/CSI
  drivers), i2cdetect ghost pattern on MSS buses, udmabuf reserved regions +
  /proc/iomem findings, tkemp-counter @ 0x60020000.
- Repo integration path: `fpga-repo-layout` (hdl/ → hdl_source.tcl →
  components/ → FIC_0_PERIPHERALS.tcl → scripts/build_fpga.sh).