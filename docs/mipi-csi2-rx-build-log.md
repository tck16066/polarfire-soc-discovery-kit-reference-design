# MIPI CSI-2 Camera Bring-up — Build Log & Notes

Branch: `mipi-csi2-rx` (off `counter-peripheral`) in
`polarfire-soc-discovery-kit-reference-design` (github.com/tck16066).
Companion doc: `docs/mipi-csi2-rx-build-spec.md` (the full milestone-1 build spec).

## TL;DR (the one-paragraph version)

The MPFS095T has **no hard MIPI CSI-2 receiver in silicon** — the camera path is
built entirely in the FPGA fabric: J11 MIPI lanes → IOD RX (D-PHY deserialize) →
Microchip's MIPI CSI-2 RX Decoder soft core → AXI4-Stream → (later) capture to DDR.
The IMX477 (RPi HQ Camera) emits **nothing until programmed over SCCB** (I2C-like
2-wire bus), and we don't know yet whether it's even powered — the user has no
multimeter. So Milestone 0 is a **fabric-side SCCB ACK probe**: a tiny hand-written
Verilog FSM that bit-bangs the SCCB address byte at the camera, twice (CAM_EN=1
then CAM_EN=0), and latches the result to two board LEDs. It answers "is the camera
powered, does CAM_EN gate its power, is the SCCB physical layer alive" with zero
vendor IP, zero Linux dependency, and zero build risk — before we invest in the
decoder IP build. The probe result **latches and holds indefinitely**, so it can be
read whenever anyone is near the board.

## 1. Why enumeration was impossible at the start

Facts established by direct board inspection (before any design work):

- Board bitstream = counter peripheral only (`tkemp-counter` @ 0x60020000, PLIC IRQ).
  No camera-related fabric logic exists in the running design.
- No `/dev/video*`, no USB enumeration (no USB host controller on this kit anyway —
  a USB camera was never an option).
- Kernel 6.18.17 (Microchip distro): V4L2 core modules present, but **no sensor
  drivers, no CSI-2 host driver, no D-PHY driver, no camera DT nodes**. Even a
  perfect bitstream wouldn't produce a `/dev/video` device without kernel work.
- Camera SCCB/I2C lines go to **fabric Bank 0 pins (J11)**, not the MSS's CoreI2C
  buses — so `i2cdetect` on i2c-0/i2c-1 can never see the camera. (Those buses
  return an identical all-ACK "ghost" pattern — floating/unmuxed-pin artifact,
  not real devices; two independent buses showing the same pattern = wiring
  artifact signature.)
- J11 pin↔ball mapping verified verbatim against kit UG (DS50003630E) Table 7-5:
  pins 11–14 = Y14/Y17/T21/T20. Signal↔ball order within those four is inferred
  from bottom silkscreen (CAM_EN/CAM_GPIO/I2C_SCL/I2C_SDA) — still flagged
  "confirm vs schematic" in the spec.

## 2. The probe: design and rationale (`camera_probe.v`)

**What it does** — a two-trial experiment latched to LEDs:

1. `CAM_EN = 1`, wait ~100 ms (power settle), bit-bang SCCB: START + {0x1A, W} +
   ACK slot, 4 attempts. Any ACK → latch `led_ack_en_hi` (LED).
2. `CAM_EN = 0`, wait, repeat. Any ACK → latch `led_ack_en_lo` (LED).
3. Hold forever (until `restart_n`).

**LED decode:**

| LED pattern | Meaning |
|---|---|
| LED hi only | CAM_EN **gates camera power** (J11 pin 15 is a switched rail) |
| both LEDs   | CAM_EN does **not** gate power (camera powered unconditionally) |
| neither     | no power, or SCCB physical-layer problem (pull-ups/wiring/inferred pin map) → check FFC seating + J45/J46 shunts visually, then address-sweep fallback |

**Why these choices:**

- *SCCB not MIPI:* the IMX477 only responds to SCCB before it's configured; MIPI
  lanes emit nothing. SCCB is the only way to ask "are you alive" pre-config.
  SCCB is I2C-compatible at the wire level → simple bit-bang, no IP.
- *Address 0x1A:* IMX477's documented SCCB slave address — **unverified** (not in
  any UG we have); if it never ACKs, the fallback is an address sweep.
- *Open-drain:* SCL/SDA driven as "pull low / release" (`assign sda = oe ? 0 : z`),
  PDC internal weak pull-ups (Bank 0 HSIO, fixed 1.8 V — matches RPi-cam 1.8 V SCCB
  levels). Internal pull-ups make slow SCCB work even if board-side pull-ups are
  absent; consequence: a probe PASS does not prove external pull-ups exist (spec
  risk 4 stays open).
- *`restart_n` active-low:* kit pushbutton polarity is unverified. With active-low
  + PDC pull-up, a wrong polarity guess degrades to "button dead" (probe still ran
  once at config) instead of "perpetual restart" (probe never settles). Fail-safe
  direction chosen deliberately.
- *Restart fans out of the existing SWITCH1 net* — see §4 (pin conflict).
- *~100 kHz bit-bang:* deliberately slow for an uncharacterized bus.

**Sim verification (Xeon, iverilog):** testbench models an IMX477-like SCCB slave
(ACKs byte 0x34 = {0x1A,W} only when "enabled"), three scenarios via `+MODE`:
MODE=0 gated camera (expect hi=1 lo=0), MODE=1 ungated (hi=1 lo=1), MODE=2 dead bus
(hi=0 lo=0). Each checks: correct address byte observed (`addr_ok`), 8 START..STOP
frames per run (2 trials × 4 attempts), and the restart path (frames 8→16).
**All 3 PASS** after the restart_n polarity change (re-verified). One TB bug was
found and fixed en route (slave model re-drove ACK through the STOP phase, holding
SDA low so STOP never detected — DUT was correct; TB now consumes the ACK slot).

## 3. Pin map (probe IO)

| Signal | Ball | Source | Notes |
|---|---|---|---|
| cam_en | Y14 (J11-11) | UG Table 7-5 (pin↔ball); signal inferred from silkscreen | Bank 0 HSIO 1.8 V |
| scl | T21 (J11-13) | same | open-drain, internal pull-up |
| sda | T20 (J11-14) | same | open-drain, internal pull-up |
| led_ack_en_hi | U20 = LED3 | kit UG Table 3-1 | repurposed from vendor GPIO demo (§4) |
| led_ack_en_lo | U21 = LED4 | kit UG Table 3-1 | repurposed from vendor GPIO demo (§4) |
| restart_n | U18 = SWITCH2 net (fan-out) | BOARD_MISC.pdc (existing) | active low; pull-up added; shared with EXT_RST_N |
| clk | R18 50 MHz osc (existing REF_CLK_50MHz net) | kit UG §3.9 | |
| rst_n | RESETN_FIC_0_CLK net (existing) | — | same reset the counter uses |
| Y17 (J11 CAM_GPIO) | — | intentionally unconnected | |

## 4. Pin-conflict discovery (integration blocker, resolved)

The base design **already constrains and ports** kit LED1 (T18), LED2 (V17) and
SWITCH1 (T19) — `MPFS_DISCOVERY_KIT_BOARD_MISC.pdc` (`-fixed true`), top-level
ports LED1/LED2 driven by OR2 gates (GPIO/MSS OR-ing pattern), SWITCH1 feeding
`MSS_WRAPPER_0:MSS_INT_F2M[10]`. A second `set_io` on the same ball would conflict.

Resolution (final): **all seven LEDs are constrained** — LED3–LED7 (U20, U21,
AA18, V16, U15) are ports driven by the vendor GPIO demo (OR2 gates fed from
`FIC_3_PERIPHERALS GPIO_OUT[2:6]` + `MSS GPIO_2_M2F`), so no free LED ball
exists. Decision: **repurpose LED3 (U20) + LED4 (U21)** — rewire their existing
pad ports (constraints unchanged, zero new LED PDC lines) from OR2_LED3/OR2_LED4
to the probe outputs; the OR2 instances, their GPIO/MSS input connections, and
the GPIO_OUT slice pins [2:2]/[3:3] are deleted. The displaced vendor path
drives nothing in practice (no Linux GPIO driver; FIC3 GPIO uninitialized), so
LED3/4 readout is unambiguous.

- restart → **fan-out of SWITCH2 (U18)**, NOT SWITCH1: `sd_invert_pins` at
  KIT.tcl:126 (and :118–125 for DIP1–8) inverts those nets — a fan-out would
  feed the probe the inverted signal (wrong-polarity restart lockout risk).
  SWITCH2 has no inversion; it is the kit's external-reset input
  (`CLOCKS_AND_RESETS_0:EXT_RST_N`), so pressing it re-runs the probe and resets
  the fabric (benign, synergistic). `-RES_PULL UP` added to the SWITCH2 PDC
  block (one token; guarantees idle-high).
- Fallback restart with no button: a board reboot re-runs the probe (fabric
  reloads from sNVM at every boot) — `ssh root@board reboot` restarts it remotely.

## 5. Repo integration map (where each piece lives)

```
script_support/hdl/camera_probe.v          RTL (imported via hdl_source.tcl)
script_support/hdl/camera_probe_tb.v       testbench (NOT registered — counter_tb precedent)
script_support/components/CAMERA_PROBE.tcl create_hdl_core (plain IO core, no hdl_core_add_bif)
script_support/MPFS_DISCOVERY_KIT_recursive.tcl   stage-1 source line (HDL-core declaration stage)
script_support/components/MPFS_DISCOVERY_KIT.tcl  top SmartDesign: 5 pad ports + instance + connections
script_support/constraints/MPFS_DISCOVERY_CAM_PROBE.pdc   set_io lines
MPFS_DISCOVERY_KIT_REFERENCE_DESIGN.tcl    PDC added to BOTH import lists (~lines 230-249)
docs/mipi-csi2-rx-build-spec.md            milestone-1 spec (patched: probe = Milestone 0)
docs/mipi-csi2-rx-build-log.md             this file
```

Integration convention (repo rules): new RTL → `script_support/hdl/` → registered in
`hdl_source.tcl` (`import_files -library work -hdl_source hdl/<file>.v`) → component
wrap Tcl → sourced bottom-up by `MPFS_DISCOVERY_KIT_recursive.tcl` → instantiated in
SmartDesign Tcl. Files not registered are never imported.

## 6. IP catalog / Milestone 1 readiness (fetch status)

Needed for the decoder build (spec §2): MIPI CSI-2 RX Decoder v6.0 (free in
encrypted form, DS50003472; IMX477 2-lane RAW8 1080p60 is on Microchip's
tested-sources list — but the Discovery Kit itself is NOT a tested platform),
plus IOD RX Generic Interface, PLL, one Training Lite per lane, CoreReset_PF.

- [x] Vault probe (2026-12-29): MIPI decoder **NOT installed** — no MIPI/CSI
  entries in either vault index (`~/.actel/vault`, `~/microchip/common/vault`;
  268 KB index.xml each) nor in components.xml. But `PF_IOD` and `Training` DO
  appear in the vault index — IOD RX / Training Lite likely installable. The
  installed Components tree holds only vendor dirs (Actel/Microchip/Microsemi).
- Fetch mechanism — CONCRETE headless path (Libero Tcl Command Reference 2026.1 +
  Install/Licensing UG §5.3): Libero has a batch Tcl command
  `download_core -vlnv "Vendor:Library:Name:Version" [-location ...]` that pulls a
  core from the web repository into the Vault — runnable via
  `libero script:download_ip.tcl` under xvfb, no GUI. (GUI alternative: Catalog →
  Add Core to Vault with a manually downloaded .cpz; offline procedure documented
  by Microchip support.) Core download hosts seen in the vault index:
  `cores-prod.actel-ip.com` (e.g. PF_IOD 1.0.218 URI) and
  `microchip-ip.com/cwps/download_index/{DirectCore,SgCore,Firmware}` (core indexes).
- [x] Repository reachability (2026-12-29): `cores-prod.actel-ip.com` answers 200
  OK from Xeon (http + https, AmazonS3-backed) — headless fetch is viable.
- [ ] Catalog fetch/install: resolve MIPI decoder VLNV first (DirectCore index
  host `microchip-ip.com` is dead/unresponsive; fallbacks: `download_latest_cores`
  batch command, cores-prod path-pattern probing, or thinkpad GUI catalog update),
  then `download_core` on Xeon. NOT needed for the probe build (milestone 0 uses
  zero vendor IP) — milestone-1 prerequisite. PF_IOD (IOD physical layer) is
  indexed at v1.0.218 with a live URI; the "Training" index hits are COREDDR_TIP
  (DDR training, NOT MIPI Training Lite) — locate the MIPI Training Lite entry.

## 7. Build & flash plan

1. Commit integration (diff-reviewed) + push + `git ls-remote` verify.
2. Build on Xeon: headless Libero (`~/libero-headless.sh script:X.tcl SCRIPT_ARGS:... logfile:...`,
   under `setsid ... < /dev/null &`, poll — terminal tool times out ~420 s).
   License: FlexLM `1702@192.168.1.244` (thinkpad server must be up).
   Pre-flight: `~/check-generators.sh` (i686 generator LINGENERATOR class of failure);
   `~/patch-generators.sh` must be re-run after every rsync (both vault copies).
3. Flash: FlashPro5 is physically on the **thinkpad**; board reboots on fabric
   reprogram (MSS + fabric are one die). Non-destructive: counter stays in the
   bitstream (spec decision), so no existing functionality is lost.
4. Verify: board SSH comes back; counter still works (sysfs
   `/sys/bus/platform/devices/60020000.tkemp-counter/`); probe LEDs latch
   (human-readable, holds indefinitely — no time pressure).
   Remote-read note: `devmem2` EXISTS on the board but raw `/dev/mem` reads are
   BLOCKED (EPERM at 0x60020000) — a future AXI-CSR probe variant would need a
   platform driver (meta-tkemp pattern) to be remotely readable; driver/DT work
   is user-owned scope, not done unprompted.

**Pre-staging (done 2026-12-29):**

- `MPFS_DISCOVERY/` project dir ARCHIVED (fresh-project trap — the synth log must
  print "Creating a new project"). Older archives + a stale `MPFS_DISCOVERY.job`
  sit at repo root (generated artifacts — commit sources only).
- Generator pre-flight: `check-generators.sh` → **ok=2 bad=0** (i686 LINGENERATOR
  class of failure clear; no rsync since the last patch, so no re-patch needed).
- License server: thinkpad:1702 **UP** (FlexLM checkout will work).
- Build command (committed script, preferred over ad-hoc launchers):
  `./scripts/build_fpga.sh all` = SYNTHESIZE (~5 min) → PLACEROUTE (~14 min) →
  HSS_UPDATE+EXPORT_FPE (~17 min). Each stage is a SEPARATE
  `libero script:... SCRIPT_ARGS:<stage>` invocation — the stages are an
  if/elseif chain, so one run never does all three unless asked. Fresh build
  ≈36 min; run under `setsid ... < /dev/null &`, poll (do not block).
- Post-synth check (mandatory): `grep -c camera_probe build_synth.log` must be
  > 0 — zero means the design does not contain the probe (usual culprit: the
  `hdl_source.tcl` import line).
- Flash: FPExpress on the thinkpad (`~/fpga/MPFS_DISCOVERY.job`, useSPI=0 →
  JTAG + sNVM, ~85 s). Programming RESETS the SoC, but the design PERSISTS in
  sNVM and reloads at next boot — the post-flash reset is normal, not a revert.
  Verify: SSH back + counter sysfs reads + LED observation.

## 8. Open questions / unverified (as of now)

- J11 signal↔ball order within pins 11–14 (inferred from silkscreen).
- IMX477 SCCB address 0x1A (general knowledge; not in UGs) — sweep is the fallback.
- CAM_EN semantics (enable vs switched power) — **the probe answers this**.
- DDR carve-out anomalies in /proc/iomem (buffer@88000000 absent; buffer@c8000000
  in a Reserved range; fragmented System RAM) — blocks Milestone 2 capture path,
  not the probe.
- MIPI decoder + IOD RX/Training catalog presence in Libero 2026.1 — §6.
- Kit pushbutton/LED polarity (worked around: active-low restart + free-ball LEDs).

## 9. Chronological log

- 2026-12-29: Board inspection (no video devices, no sensor drivers, ghost i2c,
  udmabuf reservations found). Kit UG + decoder UG read. Build spec written
  (commit b98e3ce on mipi-csi2-rx). Probe RTL + TB written; iverilog sim all-3-PASS
  (after TB ACK-slot fix). restart_n polarity change applied + re-verified.
  Integration subagent dispatched (pin-conflict-aware); [results pending]
- 2026-12-29 (cont.): User lifted the build gate ("fetch and build", no
  babysitting) and asked for detailed notes (this file). Findings: license server
  UP; board `devmem2` present but raw /dev/mem reads EPERM (any future CSR
  readback needs a platform driver — user-owned scope); vault probe → MIPI
  decoder absent, PF_IOD/Training present in index; fetch mechanism = IP Catalog
  update or manual CPZ via Add Core (UG0806 §5). Build pre-staged: project dir
  archived, generator pre-flight ok=2/bad=0, `build_fpga.sh` confirmed as the
  committed build path. Integration subagent report: [pending]
- 2026-12-29 (integration): subagent hit iteration cap again; Task B done,
  mechanical edits scripted (verified, then run by main agent). LED blocker
  resolved: all 7 LEDs constrained → LED3/LED4 (U20/U21) repurposed from the
  vendor GPIO demo (OR2_LED3/4 excised). Restart source = SWITCH2 (U18) fan-out
  — SWITCH1/DIP1-8 rejected (`sd_invert_pins` would feed the inverted signal).
  Remaining edits applied by main agent: hdl_source import, recursive source,
  CAMERA_PROBE.tcl, top SD (3 pad ports + instance + 8 connections), CAM_PROBE
  PDC + both root-Tcl lists, SWITCH2 pull-up, RTL header pin-map fix.
  Commit + build: [pending]
- 2026-12-29 (build 1 + fix): committed c1577e4, pushed (ls-remote verified).
  Build 1 (fresh project, ~13:29): synth FAILED at top-SD generation —
  "Non PAD pin 'CAMERA_PROBE:scl' is not allowed to connect to top level PAD
  port" (KIT.tcl:247). Rule: top-level ports declared -port_is_pad {1} are
  true PAD ports and reject non-PAD instance-pin connections; the LED3/LED4
  and CAM_EN precedent is plain ports promoted by auto_promote_pad_pins
  -promote_all 1 (cam_en connection on the prior line succeeded, proving the
  plain-port shape). Fix: drop -port_is_pad from SCL/SDA (plain INOUT ports;
  connections + PDC unchanged). PNR/FPE errors were downstream of the synth
  failure; no new .job exported (Dec-27 job intact = rollback safe).
  Side finding: headless core download works — PF_OSC/PF_CCC/CORERESET/
  PFSOC_INIT_MONITOR fetched automatically during synth (the Milestone-1
  fetch path, no catalog-update step needed). Build 2: [pending]
- 2026-12-29 (build 2 + flash + verify): Build 2 from 253a4d1 — all stages
  rc=0: synth 13:34-13:39, P&R 13:39-14:19 (40 min), FPE 14:19-15:02 (43 min).
  Job 5,821,461 B, entire-bitstream digest bb3aef46...; post-synth check
  grep -c camera_probe build_synth.log = 7 (probe elaborated).
  Flash ~15:04 via thinkpad FPExpress: FLASH OK (PROGRAM PASSED). Prior job
  backed up to ~/fpga/MPFS_DISCOVERY.job.bak-1229; rollback = basecounter.job.
  Board verification (post-reset): up 1 min, /dev/tkemp-counter present,
  sysfs counter=123 and registered in dmesg ("tkemp-counter registered
  phys 0x60020000") — fabric loads from sNVM; counter + AXI path intact after
  the OR2_LED3/4 excision. Probe ran at configuration; LED3/LED4 hold the
  latched result (physical readout — pending user observation).
  Milestone 0 hardware verdict: [pending LED read]
- 2026-12-29 (milestone 0 verdict): board photo + user readout — LED3 solid
  amber, LED4 dark => PROBE PASS. Camera ACKed SCCB 0x1A only during the
  CAM_EN=1 trial. Confirms: (1) CAM_EN gates the camera power rail (the
  pin-15 switched-rail hypothesis, now measured-by-function), (2) IMX477
  alive and ACKing at 0x1A, (3) SCCB physical layer good end-to-end incl.
  the inferred J11 signal<->ball mapping (Y14/T21/T20), (4) LED4 dark rules
  out a stuck-low bus (a false-ACK artifact would have latched both LEDs).
  MILESTONE 0 COMPLETE — no multimeter required at any point.
  Open for milestone 1: J45/J46 shunt position (user); decoder-CSRs
  observation channel (platform driver = user-owned scope call, or
  SmartDebug-over-JTAG); IMX477 needs an SCCB init sequence before any
  MIPI traffic (CoreI2C-to-J11 rewiring candidate; probe retires, freeing
  T21/T20); decoder IP VLNV/fetch recon in flight.
- 2026-12-29 (debug mailboxes): user directed extending the counter driver
  with general-purpose mailbox registers as debug aids. RTL: counter_axi_slave.v
  gains MBX0..MBX4 = 5x32-bit RW scratch registers @ 0x10-0x20 (byte-strobed
  writes, reset-to-0; read case + w_start_ok extended). DT reg window is 0x470
  bytes -> no device-tree change needed. TB: Test 4 invalid-address probe moved
  0x10 -> 0x24 (0x10 is now valid); new Test 8 (reset value, distinct-pattern
  write/readback x5, untouched-MBX3 check) + Test 9 (byte strobe: 0xDEADBEEF +
  WSTRB=0011 -> 0xDEAD3344). Sim gate (iverilog -g2005): ALL TESTS PASSED, 9 tests.
  Driver (meta-tkemp): sysfs mbx0..mbx4, hex show / kstrtouint base-0 store.
  Deploy order constraint: new fabric MUST be flashed before the new driver
  (reading 0x10 on the old fabric = AXI SLVERR -> potential RISC-V load fault).
  Build 3 (mailbox fabric) + bitbake prebuild kicked off in parallel on Xeon.
- 2026-12-29 (milestone 1 recon — deleg_8223eeb9, read-only):
  Q1 decoder IP resolved: VLNV Microchip:SolutionCore:mipicsi2rxdecoderPF:6.0.0
  (catalog name carries the PF suffix; source = Microchip's
  polarfire-soc-video-kit-reference-design repo TCLs). cores-prod URLs
  HEAD-verified 200: .../DirectCore/Microchip/SolutionCore/
  mipicsi2rxdecoderPF/6.0.0/{core_xml,other_filesets}.zip; companions:
  MIPI_TRAINING_LITE/1.0.0, SgCore/Actel/SystemBuilder/PF_IOD_GENERIC_RX/
  2.1.110, VDMA/1.0.0 (all 200). URL pattern:
  https://cores-prod.actel-ip.com/{location}/{Vendor}/{Library}/{Name}/{Version}/...
  (403 = definitive miss; fake-key control verified). No MIPI/CSI catalog
  index in the Libero install.
  Q2 CoreI2C map: fabric CoreI2C @ 0x40000200 = /dev/i2c-1 on the board
  (MSS I2C @ 0x2010a000 = /dev/i2c-0; both microchip-corei2c driver).
  Current SCL/SDA -> RPI_I2C_* -> F18/E18 (RPi 40-pin header). T21/T20 sole
  owner = camera_probe PDC (retirable). Rewire to T21/T20 = clean: repoint
  KIT.tcl:268-269, retire probe PDC entries, add set_io LVCMOS18 + pull-ups;
  NO wrapper changes, NO device-tree changes (controller stays @ 0x40000200;
  fabric pins are not under MSS pinctrl). Consequence: IMX477 SCCB appears on
  /dev/i2c-1; sensor init sequence runs from Linux i2c tools — no fabric SCCB
  master needed.
  Next: pre-fetch core zips to /tmp (vault install after build 3), clone the
  video-kit repo for the IMX477 init sequence + capture-path reference.
- 2026-12-29 (milestone 1 prep — prefetch + video-kit reference):
  Core zips prefetched + unzip -t VALID, staged ~/fpga/mipi_cores_staging/ on
  Xeon: mipicsi2rxdecoderPF 6.0.0 (core_xml 6,960 B + other_filesets
  1,513,741 B), MIPI_TRAINING_LITE 1.0.0, PF_IOD_GENERIC_RX 2.1.110, VDMA
  1.0.0. Vault install deferred until build 3 completes (no vault mutation
  mid-build). Video-kit repo cloned (/tmp/video-kit-ref, 4.0 MB): RAW_BAYER
  design = working template — core list incl. mipicsi2rxdecoderPF 5.0.0
  (theirs; we fetched 6.0.0), MIPI_TRAINING_LITE 1.0.0, PF_IOD_GENERIC_RX
  2.1.110, VDMA 1.0.0, PF_CCC/PF_CLK_DIV (clocks), COREAXI4INTERCONNECT
  2.8.103, CORERESET_PF; per-core configurator TCLs under
  script_support/components/RAW_BAYER/ (mipicsi2rxdecoderPF_C0.tcl etc.)
  = ready-made settings to adapt. Their sensor = IMX334, NOT IMX477 — no
  IMX477 init sequence in repo (zero sccb/sensor-init hits); IMX477 register
  table must come from a public source or Sony map during M1 execution.
  dtso_overlay/ + constraints/ present for DT/constraint reference.
- 2026-12-29 (milestone 1 prep — IMX477 init sources staged): two proven
  register-table sources at ~/fpga/imx477_ref/ on the Xeon:
  (1) radxa/allwinner-bsp imx477_mipi.c (1872 lines) — full table set incl.
  sensor_default_regs + sensor_1080p60fps_regs, but driver configured 4-lane
  (V4L2_MBUS_CSI2_4_LANE). (2) Raspberry Pi kernel rpi-5.10.y
  drivers/media/i2c/imx477.c (2309 lines) — the RPi's own driver, ENFORCES
  2 data lanes ("only 2 data lanes are currently supported"), mode_common_regs
  + 4056x3040/2028x1520/2028x1080/1332x990 mode tables (no explicit
  1920x1080 entry — verify which mode maps to the HQ-cam 1080p target).
  Plan: cross-reference the two tables to identify lane-count/rate-encoding
  registers, adapt radxa 1080p60 to 2 lanes; feed via /dev/i2c-1 (i2c tooling
  on board TBD). Also from video-kit RAW_BAYER: their chain adds
  IMX334_IF_TOP + CORERXIODBITALIGN_C1 + CAM_IOD_TIP_TOP blocks; decoder
  params g_DATAWIDTH:10 / g_FIFO_SIZE:12 / g_LANE_WIDTH:4 (theirs, RAW10
  4-lane — adapt to our 2-lane RAW8 target per UG tested-sources).
- 2026-12-29 (milestone 1 integration requirement + external review reconciliation):
  REQUIREMENT: J11-11 (Y14, CAM_EN) must remain driven when camera_probe
  retires — the probe drives it high and the camera only ACKs with it high
  (M0, hardware-verified). M1 integration must include a permanent driver
  for Y14; preferred: a Linux-controllable fabric GPIO so the sensor can be
  power-cycled before init.
  External-review cross-checks: (1) "mainline has imx477.c" is WRONG —
  verified against torvalds/linux master: drivers/media/i2c contains
  imx471 but NOT imx477, and no Kconfig entry. Real sources = RPi
  downstream rpi-5.10.y (IMX477_XCLK_FREQ=24000000 confirmed in source,
  2-lane enforcement confirmed at probe-attach) + radxa BSP, both staged.
  (2) MSS_I2C_1-to-fabric routing unnecessary — design already has CoreI2C
  @ 0x40000200 = /dev/i2c-1; repointing its pins = 2 KIT.tcl lines + PDC.
  (3) Full V4L2 stack path (kernel sensor driver + CSI-RX/VDMA kernel
  drivers + DT overlay + media-ctl) = later option, outside M1 scope
  (user-owned kernel/DT territory). (4) Lane pin candidates (clk J11-8/9,
  data 2/3+5/6) to cross-check against UG Table 7-5 during M1 (lane balls
  still schematic-unconfirmed).
- 2026-12-29 (J11 pinout cross-check + J45/J46 correction):
  Cross-checked external review's J11 pinout against spec §2.2 (verbatim UG
  Table 7-5 transcription): lane pins CONFIRMED — 2/3 = B11/C11 (RX0±),
  5/6 = A10/B10 (RX1±), 8/9 = B12/A12 (CLK±), all Bank 1; GND 1/4/7/10 OK.
  Three errors in the external review: pin 15 = 3.3 V camera power (NOT
  GND); pin 12 = Y17 CAM_GPIO (NOT NC); pin 11 = Y14 CAM_EN (not CAM_GPIO).
  Still open (spec §11 caveat): pair polarity + signal<->ball order for pins
  2-14 remain silkscreen-inferred — confirm vs kit schematic before locking
  PDC; the external review repeats the same inference layer, does not
  resolve it.
  CORRECTION TO OUR OWN EARLIER FRAMING: UG §2.2.1 (spec §2.3) documents
  J45 pins 2-3 = 2.5 V as "MIPI RX and Ethernet operation" (pins 1-2 =
  3.3 V = "RPi GPIO and mikroBUS", board default); J46 (VDDAUX1) must
  match. "Move J45+J46 to 2.5 V before first MIPI power-up" is a DOCUMENTED
  M1 PREREQUISITE, not merely a fallback-if-lock-fails step. M0 is
  unaffected either way (SCCB = Bank 0 fixed 1.8 V; camera power = pin 15
  direct 3.3 V — both independent of J45). Side effect per UG: the same
  rail feeds RPi 40-pin header + mikroBUS, dropping them to 2.5 V logic —
  documented acceptable for bring-up (nothing else connected; M1 rewiring
  frees the RPi-header I2C anyway). USER ACTION: physically move J45+J46
  shunts to pins 2-3 before the M1 lane-live image is powered.
  Also adopted: power-cycle Y14 (CAM_EN) low-to-high before re-running
  sensor init (IMX477 state-machine lockup risk) — reinforces the
  Linux-controllable fabric GPIO planned for Y14 in M1.
- 2026-12-29 17:35 (mailbox milestone — hardware verification PASS):
  Build 3 (counter slave + MBX0-4): all stages rc=0 (synth 6 min, P&R 41 min,
  FPE 43 min; job 5,820,391 B @ 17:25:33). Flashed 17:29:22 (PROGRAM PASSED,
  1:30 elapsed); board auto-rebooted; counter alive => new fabric healthy.
  OTA deploy (tkemp-counter-deploy.sh): marker sha256 match, /dev/tkemp-
  counter present, clean END 17:33:40.
  Board verification (17:35 Xeon / 22:35 board): sysfs attrs now include
  mbx0..mbx4; counter regression 231->233 monotonic; write/readback exact on
  all five (CAFEBABE / DEADBEEF / 01020304 / A5A55A5A / 12345678); modinfo
  description ends "/HEARTBEAT/MBX0-4" (new module confirmed).
  Note: board SSH host key changed after re-image — new rootfs regenerates
  host keys at first boot (not persisted in image). Xeon accepted the new
  ED25519 key during deploy; Mac known_hosts refreshed; stored fingerprint
  SHA256:wlaxv8gCvThBuHghtye+WaLlgowQC045vwFREFsNDKI matches the announced
  board key. Benign, expected.
  Debug-infrastructure milestone CLOSED. Next: Milestone 1 (vault install
  of staged cores, CoreI2C rewire to T21/T20, Y14 GPIO driver, decoder
  integration). J45/J46 -> 2.5 V shunt move still queued for user before
  M1 lane-live power-up.
- 2026-12-29 (M1 prep - vault mechanics + core prefetch path):
  J45/J46 shunts moved to 2-3 (2.5 V) by user; board power-cycled (clean
  poweroff + smart plug per board-ops protocol; ping/ssh/uart all confirmed
  down before plug-off). Boot verified after move: counter alive, mbx0-4
  present, mbx0 reset 0x00000000, mbx2 write/readback 0x01020304 OK, dmesg
  registration clean, no SSH host-key churn (keys persisted on new rootfs).
  Vault mechanics mapped: Libero resolves IP from ~/.actel/vault (user) +
  ~/microchip/common/vault (install-shared), identical layout
  Components/<Vendor>/<Library>/<Name>/<Version>/{pkg,p<N>,fs} + index.xml
  catalog. COREI2C et al already installed; NO MIPI/SolutionCore cores
  present in either vault.
  Standalone acttclsh (bin64) runs once LD_LIBRARY_PATH includes
  Designer/lib64 (the ksh wrapper only presets that; /bin/ksh absent on
  Fedora), but it is a plain TCL shell - download_core is NOT available
  outside the Libero build environment. Build-3 log proves download_core
  works headlessly in-build: "Core ... was successfully downloaded" for
  every core (wildcard VLNVs resolve to concrete versions).
  => M1 core install path: 4 pinned download_core lines added to the
  ROOT.tcl try{} block (fab8ee8): mipicsi2rxdecoderPF:6.0.0,
  MIPI_TRAINING_LITE:1.0.0, VDMA:1.0.0 (-location .../DirectCore),
  PF_IOD_GENERIC_RX:2.1.110 (-location .../SgCore). Versions match the
  staged+validated zips in ~/fpga/mipi_cores_staging (manual vault-install
  fallback if a fetch ever fails; try{} means a failed fetch surfaces as a
  component-generation error, never a silent bad bitstream).
  Video-kit decoder configurator params (their RAW10 4-lane reference):
  g_DATAWIDTH:10 g_FIFO_SIZE:12 g_FORMAT:0 g_INPUT_DATA_INVERT:0
  g_LANE_WIDTH:4 g_NO_OF_VC:1 g_NUM_OF_PIXELS:1 - to be adapted to 2-lane
  RAW8 per spec during integration.
  Next: M1 integration - decoder + companion component TCLs, CoreI2C rewire
  to T21/T20, permanent Y14 CAM_EN drive, lane PDC, sim gate, build.
---

## 2026-12-29 (late) — Milestone 1: MIPI CSI-2 RX chain integration (code complete, sim-gated, build kicked off)

### Goal

Get IMX477 (RPi HQ) MIPI CSI-2 traffic off the J11 connector and into fabric
registers/LEDs observable from the board, with zero Linux driver work: M1 is
proven or falsified by two LEDs.

### Chain topology (bottom-up)

```
J11 lanes (B11/C11, A10/B10, B12/A12, Bank 1 @ 2.5 V)
  -> PF_IOD_GENERIC_RX 2.1.110 (2-lane D-PHY RX I/O, per-lane delay lines)
  -> 2x MIPI_TRAINING_LITE 1.0.0 (per-lane bit alignment, AUTO_RE_TRAINING:1)
  -> CAM_IOD_TIP_TOP (training-done AND2 aggregate; reset gating)
  -> mipicsi2rxdecoderPF 6.0.0 (2-lane static, RAW8, 1 px/clk, FIFO 12)
  -> PF_CCC_C1 2.2.220 (PLL: RX_CLK_G ~74.25 MHz -> PARALLEL_CLK ~148.5 MHz)
  -> camera_status (cam_en hard-tie Y14, LED3 sticky link, LED4 heartbeat)
  all wrapped in IMX477_IF_TOP, instantiated in MPFS_DISCOVERY_KIT as
  IMX477_IF_TOP_0 (replaces the M0 CAMERA_PROBE instance).
```

### Block-by-block rationale

**PF_IOD_GENERIC_RX_C0** — kit component with lane-count changes only:
`IO_NUMBER:4->2`, `RXD_SPLIT_WIDTH:4->2`, `RX_IOG_ARCHETYPE:RX_DDRX_L_DYN_X4
->RX_DDRX_L_DYN_X2` (**UNVERIFIED** — the generator validates archetypes at
component creation; if X2 is rejected the build log says so and we iterate),
`DATA_RATE:500->594` (594 Mbps/lane = 1080p60 RAW8 over 2 lanes). RATIO/DATA_
RATIO/DATA_WIDTH/RXCTL_SPLIT_WIDTH kept at kit values (semantics not derived;
the kit's 4+1-lane config is the only reference).

**MIPI_TRAINING_LITE_C0** — verbatim kit component (`AUTO_RE_TRAINING:1`).
Two instances (one per lane). With AUTO_RE_TRAINING the core uses
TAP_DELAYS_I/VALID_WIN_LEN_I/FALSE_FLG_THRESHOLD_I; CAM_IOD_TIP_TOP ties them
to the kit's constants (`00001010`, `00000111`, `1010`) verbatim.

**CAM_IOD_TIP_TOP** — kit wrapper reduced 4 lanes -> 2: AND4 aggregate ->
AND2, L2/L3 instances/slices/ports removed. Reset gating verbatim:
`RESET_CAM_TRAIN` (CORERESET, clocked by RX_CLK_G) releases the training cores
only when `FABRIC_RESET_N & CLK_TRAIN_DONE` (AND2_0); the two per-lane
`TRAINING_DONE_O` feed AND2_1 -> `training_done_o`.

**mipicsi2rxdecoderPF_C0** — 6.0.0 with the XML's parameter names (the video
kit's 5.1.0 `g_DATAWIDTH/g_LANE_WIDTH/g_NO_OF_VC` no longer exist):
`G_NUM_LANES:2` (static: `G_DYNAMIC_LANES_EN:0` makes G_NUM_LANES operative,
G_MAX_LANES ignored-but-passed), `G_DATAWIDTH_MAX:8` (RAW8), `G_NUM_OF_PIXELS:1`
(PIXEL_CLOCK = pixel rate ~148.5 MHz; DATA_PXL0_O carries the pixel),
`G_FIFO_SIZE:12`, `G_FORMAT:0` (native parallel — the AXI4-Stream TDATA_O et al.
ports are pruned by the generator in this mode).

**PF_CCC_C1** — kit PLL retuned for our rate: `PLL_IN_FREQ_0:62.5->74.25`
(RX_CLK_G = 594/8), `GL0_0_OUT_FREQ:170->148.5`. VCO = 148.5 x 6 = 891 MHz;
PD ref = 74.25/5 = 14.85 MHz; feedback = 60 (integer). The PLL input is the
IOD's recovered clock, so PARALLEL_CLK tracks the sensor's actual lane rate.

**camera_status** (new HDL core, `hdl/camera_status.v` + TB) — everything
clocked by PARALLEL_CLK so the outputs die with the camera (correct: no camera
=> no LEDs):
- `cam_en` = constant 1'b1 -> Y14 (M0 proved config-time enable works; no
  register, no software).
- `led_link` (LED3/U20): 2FF-synced + sticky `training_done` — solid = IOD/
  training chain came up; dark = it never did.
- `led_frame` (LED4/U21): sticky `frame_seen` gated MSB of a free-running
  blink counter, `BLINK_BITS=27` default => ~1.1 Hz @ 148.5 MHz; TB overrides
  to 8. Blinking = frames through the decoder; dark = no FRAME_END ever.

**Decoder reset/lock chain** (mirrors kit IMX334_IF_TOP): `DFN1_2` syncs
`training_done_o` into the RX_CLK_G domain; its Q is the synchronized reset
release for `RESET_CAM_DEC`/`RESET_CAM_PIX` **and** drives the decoder's
per-lane `TRAINING_DONE_I[1:0]` (both bits from the aggregate — clean release,
same domain as CAM_CLOCK_I). `DFN1_1` syncs the CCC PLL lock; `AND2_0` gates
it with the synced TRNG reset -> `CAM_PLL_LOCK_I` + training reset release.
`RESET_CAM_DEC/PIX` tie INIT_DONE/FPGA_POR_N to VCC (the kit fed a top-level
INIT_DONE port; ours is gated by EXT_RST_N <- DFN1_2_Q and PLL_LOCK <-
DFN1_1_Q, strictly later than fabric init anyway).

**Decoder AXI4-Lite tied off** (M1 decision): inputs AWVALID/AWADDR/WVALID/
WDATA/BREADY/ARVALID/ARADDR/RREADY -> GND; all eight outputs marked unused.
The CSR block is unreachable from fabric in M1 — observation is via hard ports
only. M2 (capture) will wire the decoder CSRs + pixel bus into the FIC0
interconnect (DEBUG_SLAVE window 0x60030000 is the natural home; NUM_SLAVES:4
would grow).

### Pin / constraint changes

- **New `constraints/MPFS_DISCOVERY_MIPI_CAM.pdc`** (replaces CAM_PROBE.pdc):
  CAM_EN Y14 LVCMOS18 OUTPUT; six lane pins `-io_std MIPI25 -fixed true
  -DIRECTION INPUT` on B11/C11 (lane 0 pair), A10/B10 (lane 1 pair), B12/A12
  (clock pair). P/N assignment follows UG Table 7-5's first-alternative
  reading (lower pin number = N side). **UNRESOLVED RISK:** the table lists
  each pair as "RX_x or RX_y"; if training never completes (LED3 dark while
  the sensor streams), swap every P/N and rebuild.
- **`MPFS_DISCOVERY_RPi.pdc`**: RPI_I2C_SDA E18->T20, RPI_I2C_SCL F18->T21,
  LVCMOS33->LVCMOS18, RES_PULL None->UP, CLAMP_DIODE OFF removed. The fabric
  CoreI2C (@ 0x40000200 = /dev/i2c-1) now reaches the J11 SCCB pins through
  the existing wrapper — no wrapper change, no device-tree change. The RPi
  40-pin header keeps its other 18 GPIO pins.
- **`MPFS_DISCOVERY_KIT_BANK_SETTINGS.pdc`**: Bank1 `-vcci 3.30 -> 2.50` —
  J45/J46 are physically on pins 2-3 (UG 2.2.1 "MIPI RX and Ethernet
  operation") since 2026-12-29; the PDC must describe the board as built.
- **`MPFS_DISCOVERY_KIT.tcl`**: SCL/SDA probe ports deleted; MIPI_RX_CLK_N/P +
  MIPI_RXD[1:0]/MIPI_RXD_N[1:0] pad ports added; CAMERA_PROBE instance and its
  8 connections replaced by IMX477_IF_TOP_0 (ACLK_I/ARESETN_I joined to the
  existing REF_CLK_50MHz / RESETN_FIC_0_CLK nets; ARST_N/TRNG_RST_N/ARESETN_I
  all from RESETN_FIC_0_CLK; cam_en/led_link/led_frame to Y14/LED3/LED4).
  SWITCH2 keeps its CLOCKS_AND_RESETS EXT_RST_N job.
- **Retired:** `camera_probe.v`/`camera_probe_tb.v` stay in `hdl/` for history
  but are no longer imported (`hdl_source.tcl` now imports `camera_status.v`);
  `CAMERA_PROBE.tcl` component removed from `recursive.tcl` (replaced by
  `CAMERA_STATUS.tcl`); CAM_PROBE.pdc deleted. The M0 LED3/LED4 readout is
  superseded by the M1 indicators.

### Build-order wiring

- `recursive.tcl`: CAMERA_STATUS in the HDL group; camera chain components
  sourced bottom-up after CORE_I2C_C0_0_WRAPPER: PF_CCC_C1, MIPI_TRAINING_LITE_
  C0, PF_IOD_GENERIC_RX_C0, mipicsi2rxdecoderPF_C0, CAM_IOD_TIP_TOP,
  IMX477_IF_TOP (each instantiates only earlier-sourced components; CORERESET
  is reused for all three reset instances).
- ROOT.tcl: `download_core` gains `Actel:SgCore:PF_CCC:2.2.220` (our PF_CCC_C1
  pins it; the IOD's dependentCores also name it). The PF_IOD_GENERIC_RX
  dependentCores (PF_IOD, PF_IOD_GENERIC_RX_UI, PF_LANECTRL,
  PF_CLK_DIV_DELAY, COREBCLKSCLKALIGN) are deliberately NOT pinned — the video
  kit proves auto-resolution works; if generation fails on a missing dependent
  the error names it and we add the line.
- io_pdc list: CAM_PROBE.pdc -> MIPI_CAM.pdc (both occurrences).

### Verification status

- `camera_status` sim gate: **5/5 PASS** (iverilog on Xeon; reset state,
  sticky link set+hold, dark-without-frames, 4 heartbeat edges/768 clocks at
  BLINK_BITS=8, re-reset clears).
- Everything else is generator-validated: component creation, SmartDesign
  generation, and synthesis will each fail loudly on a wrong pin name, bad
  archetype, or missing dependent core. Expected first-build failure candidates
  (in order): (1) RX_DDRX_L_DYN_X2 archetype rejected, (2) a 6.0.0 pin name
  mismatch (FRAME_VALID_VC0..3_O assumed unconditional; TRAINING_DONE_I[1:0]
  width assumed pruned to 2 lanes), (3) MIPI25 io_std not available on our
  Bank-1 balls, (4) PF_IOD dependent core missing from the vault.

### IMX477 init (still pending — M1b)

The sensor emits no MIPI traffic until programmed over SCCB. Register tables
are staged (`~/fpga/imx477_ref/`: rpi-5.10.y 2-lane tables + radxa
`sensor_1080p60fps_regs` 4-lane). M1b plan: convert to an i2c-setinit script
for /dev/i2c-1 (CoreI2C now on T20/T21), diff the 2-lane vs 4-lane tables to
isolate lane-count/rate-encoding registers, then power the camera and watch
LED3/LED4. M1 (this build) proves the fabric chain + pin integrity; the sensor
side is exercised after.### M1 build attempts — diagnosis log (Dec 29 evening)

Timeline of the first M1 integration build and the two failures it hit:

1. **19:36 — stale-project trap.** First `./scripts/build_fpga.sh all` reused the
   existing `MPFS_DISCOVERY/` project directory from build 3 and synthesized the
   OLD `camera_probe` design (zero MIPI mentions in `build_synth.log`, log said
   "Open existing project"). Lesson: `build_fpga.sh` opens an existing project
   instead of recreating it — archive `MPFS_DISCOVERY/` before any rebuild whose
   component Tcl changed, and confirm "Creating a new project" in the log. (The
   script's own comments document this; it bit us anyway.)

2. **19:44 — fresh build, first real failure.** After archiving, all five MIPI
   cores downloaded successfully and `PF_CCC_C1` + `MIPI_TRAINING_LITE_C0`
   generated, but the build died at `components/PF_IOD_GENERIC_RX_C0.tcl`:

   ```
   Error: Cannot find Spirit core configuration file for vendor:Actel
          library:SystemBuilder name:PF_IOD_GENERIC_RX version:2.1.110.
   Error: The command 'create_and_configure_core' failed.
   ```

3. **Diagnosis rounds (vault archaeology).** Things checked and ruled out:
   - Core present in the shared vault (`pkg/`, `fs/p0f0/PF_IOD_GENERIC_RX.xml`,
     index entry) — not a missing download.
   - Manually extracted the un-extracted filesets (PAGE/TCL for
     PF_IOD_GENERIC_RX; ADLTCL/TGIGEN_PRESET for its five dependent cores
     PF_IOD, PF_IOD_GENERIC_RX_UI, PF_LANECTRL, PF_CLK_DIV_DELAY,
     COREBCLKSCLKALIGN), matching the working cores' `fs/p<N>f<M>` layout —
     still failed. (Red herring, but the vault now matches a working
     SystemBuilder core's layout; backup at `/tmp/dep_vault_backup_1955`.)
   - Family filter: ruled out — `PF_SRAM_AHBL_AXI` (another SystemBuilder core)
     configured fine in the same build, and Libero's own `debug_iod` command
     documents PF_IOD_GENERIC_RX on PolarFire SoC.
   - Parameter validation: ruled out — `rules.tcl`/`core.tcl` do no choice
     checking, and UG0850 explicitly says "set the number of Data I/Os
     according to the number of lanes" (IO_NUMBER = lanes = 2 is documented).
   - Missing presets: ruled out — `genericif_RX_MIPI_DDRX_L_X4.xml` (the preset
     the generator hardcodes for MIPI mode) exists in PF_IOD's
     TGIGEN_PRESET_FILESET. Side discovery: vault fileset indices follow
     **archive order**, not alphabetical (PF_CCC's working layout proved it:
     Verilog→p1f0, ADLTCL→p1f1).
   - XML structure: ruled out — the core XML has no `spirit:configurations`
     section, but neither do the working cores (normal for these generators).
   - **Bisection:** swapped in the video kit's original 4-lane
     `PF_IOD_GENERIC_RX_C0.tcl` verbatim → identical error → our parameter
     edits (IO_NUMBER:2, X2 archetype, DATA_RATE:594) were NOT the cause.

4. **Root cause: core version vs Libero release.** The Libero SoC v2026.1
   release notes list **PF_IOD_GENERIC_RX 2.1.117** as the production version
   ("Enhanced configuration guidance for data rate versus fabric clock speed";
   SPR 01656398 fixes whole-number data-rate handling). The 2.1.110 package we
   used is 2022-era packaging: the video-kit reference design targets Libero
   v2023.2/v2024.1 (RAW_BAYER compatibility matrix), and Microchip's own
   mpfs250-video-kit-drm design uses 2.1.116 with v2025.2. Libero 2026.1's
   `create_and_configure_core` cannot resolve the old package — and the error
   text ("Cannot find Spirit core configuration file") misleadingly suggests a
   missing vault file rather than an unresolvable package generation.

5. **Fix (commit `cbad069`):**
   - `MPFS_DISCOVERY_KIT_REFERENCE_DESIGN.tcl` + `PF_IOD_GENERIC_RX_C0.tcl`:
     `PF_IOD_GENERIC_RX:2.1.110` → `:2.1.117`.
   - Second failure surfaced one component later: `IMX477_IF_TOP.tcl` line 106 —
     `sd_mark_pins_unused` on the decoder's AXI4-Lite outputs → "Cannot mark
     pin to unused when it belongs to Bus Interface Pin." Fix: leave the AXI
     outputs unconnected (inputs stay tied to GND; the decoder's reset
     `Control_Register=0x1` enables it without any CSR access — fine for M1,
     which observes via hard ports). The kit's alternative is exploding
     AXI4Lite_Target_IF into scalar/bus ports and promoting them through the
     hierarchy; not needed for M1.
   - The 2-lane params were validated by this build: 2.1.117 accepted
     IO_NUMBER:2, RX_DDRX_L_DYN_X2, DATA_RATE:594, and pulled
     COREBCLKSCLKALIGN 3.0.100 in as `PF_IOD_GENERIC_RX_C0_TR`.

6. **20:25 probe → full chain generates:** `PF_IOD_GENERIC_RX_C0` ✓,
   `mipicsi2rxdecoderPF_C0` 6.0.0 ✓, `CAM_IOD_TIP_TOP` ✓, `IMX477_IF_TOP` ✓,
   top-level `MPFS_DISCOVERY_KIT` ✓, derived SDC ✓.
   **SYNTHESIZE rc=0 @ 20:31:56.**

7. **20:32 — pnr → fpe chain launched** (tmux `m1build2`, expect ~85 min based
   on build 3: 41 min P&R + 43 min FPE). Next: flash via ThinkPad
   `flash_board.sh`, then first-light readout — LED3 solid = lane training
   done (sticky), LED4 ~1 Hz heartbeat = decoder frame activity.

**Reusable lesson:** match core versions to the Libero release — check the
release notes' core-version status table before trusting a reference design's
pinned VLNVs. A reference design written for an older Libero (video kit:
v2023.2) can carry core packages the newer tool cannot resolve, and the
resulting error points at the vault, not the version.### M1 build attempt 2 — P&R bank-voltage conflict (Dec 29, 20:42–20:49)

Synthesis was clean (rc=0 @ 20:31:56), but the first place & route failed:
`PLACEROUTE END rc=1` @ 20:42:04, and the FPE stage (which re-runs P&R)
failed identically. **330 errors = 33 unique pins × 10 re-runs**:

```
Error: macro is incompatible with this IoBank
Error: [19138256]: PDCPF-13: Illegal or Invalid assignment to Package pin.
       [set_io -port_name RPI_GPIO20 -pin_name B14 -fixed true -io_std LVCMOS33 ...]
```

The 33 pins are every explicit `LVCMOS33` pad in Bank 1: 17 RPi GPIOs,
12 mikroBUS, 4 MAC/VSC (MDIO_PAD, MAC_0_MDC, VSC_RESETN, VSC_TXDIS_SRESETN).
Moving Bank 1 VCCI 3.30 → 2.50 (the J45/J46 shunt change) made the 3.3 V IO
macro incompatible with the bank. Two tooling lessons fell out:

1. **`set_iobank -update_iostd true` does not override explicit per-pin
   `-io_std`.** A bank-voltage change must be propagated to every per-pin
   standard in that bank by hand.
2. **Synthesis does not check IO banks — P&R does.** That is why the 20:25
   synth probe passed and this only surfaced at place & route. Also:
   `build_fpga.sh` exits 0 even when a Libero stage fails, and `all` keeps
   going through failed stages (a failed synth burns ~80 min on pnr+fpe).
   Sequential stages must be gated on the log's rc markers, not shell `&&`.

The fix: convert exactly those 33 pins to `LVCMOS25` (commit `b7436b1` —
MAC.pdc ×4, mikroBUS.pdc ×12, RPi.pdc ×17). The 4 `LVCMOS33` pins in
`MPFS_DISCOVERY_I2C_LOOPBACK.pdc` sit on a different bank and were left
alone; verify such fixes by cross-checking the failing-pin list against
per-file LVCMOS33 counts, never by a blanket sed across all PDCs.

Two confirmations from the failure list itself: the 6 `MIPI25` lane pins
(B11/C11/A10/B10/B12/A12) did **not** error — MIPI25 on a 2.50 V bank is
valid, the camera IO was right all along. And with J45/J46 on pins 2–3 the
Bank-1 rail is physically 2.5 V, so LVCMOS25 is the electrically honest
standard for these idle demo IOs (nothing on the RPi header, mikroBUS socket,
or Ethernet PHY is used by the camera design; MDIO idles under the PHY's
pull-up).

**20:49 — gated rebuild launched** (tmux `m1build3`): synth → pnr → fpe with
each stage gated on its rc marker (`/tmp/m1_build_chain.sh`, markers
GATE1-FAIL / GATE2-FAIL / BUILD-OK / BUILD-FAIL in `/tmp/m1_b3.log`).
Project archived as `MPFS_DISCOVERY_stalem1_2055` first (PDC edits are
copied into the project at creation — the stale-project trap applies to
constraints too, not just component Tcl).### M1 rate calibration + SCCB init prep (Dec 29, ~21:00)

While the P&R-failure rebuild ran, extracting the IMX477 init tables exposed
a calibration error the build itself could not catch:

- **The rpi downstream driver hard-enforces a 450 MHz per-lane link.**
  `IMX477_DEFAULT_LINK_FREQ = 450000000` (imx477_rpi.c:48) and the probe
  rejects any DT `link-frequencies` value other than exactly that
  (lines 2117–2118). Our fabric was configured for `DATA_RATE:594` — a
  placeholder that matched no clean rate (1080p60 RAW8 2-lane would be
  497.7 Mbps/lane, RAW10 622) and whose own component comment said "refine
  once the IMX477 register table pins the exact sensor PLL rate".
- **The tables pin it at 450, RAW8.** `mode_2028x1080_regs[]` ("1080p 50fps
  cropped") is internally consistent with 450 Mbps/lane × 2 lanes / 8 bits =
  112.5 Mpx/s ≈ 2028×1080@50fps — i.e. the mode streams **RAW8**, which also
  matches the decoder config (`G_FORMAT:0`, `G_DATAWIDTH_MAX:8`). The
  `IMX477_PIXEL_RATE = 840000000` define is a nominal V4L2 control value,
  not the MIPI rate.
- **Retune (commit `0f8be3d` + comment cleanup `de78d10`):** IOD
  `DATA_RATE:594 → 450`; PF_CCC_C1 `PLL_IN_FREQ_0:74.25 → 56.25` (RX_CLK_G =
  450/8), `GL0_0_OUT_FREQ:148.5 → 112.5`, `GL0_0_DIV:6 → 8` → VCO =
  112.5×8 = 900 MHz (≈ the proven 891), PD ref = 56.25/5 = 11.25 MHz,
  integer feedback = 900/11.25 = **80** exactly. The PLL tracks the sensor's
  actual rate because its input is the IOD's recovered clock; the declared
  frequencies feed the divider math and constraints. `camera_status`
  `BLINK_BITS` unchanged (2^27/112.5 MHz ≈ 1.2 Hz, still ~1 Hz). No RTL
  changed → no re-sim needed. Gated rebuild relaunched 20:56 (project
  archived as `MPFS_DISCOVERY_stalem1_rate594`).
- Training tap/window constants in `CAM_IOD_TIP_TOP` (TAP_DELAYS_I
  00001010, VALID_WIN_LEN_I 00000111, FALSE_FLG_THRESHOLD_I 1010) are kit
  template values under `AUTO_RE_TRAINING:1` — left as-is; if first light
  shows training failing at 450, these are the first suspects.

**SCCB init script generated** (`scripts/imx477_init.py`, committed):
308 common + 97 mode registers extracted verbatim from the driver tables
(line ranges 164–473 / 689–788, boundary-checked), wire format matching the
driver's `imx477_write_reg` — one `i2c_master_send` of `[reg_hi, reg_lo,
val8]` per register → `smbus.write_i2c_block_data(0x1A, ...)`. Stream-on =
reg `0x0100` (MODE_SELECT) = 1 after a 50 ms settle; the driver's
`extra_regs` is empty for IMX477 (only the imx378 variant adds 3 regs).
Chip-ID sanity check reads 0x0016 (expect 0x0477) via `i2ctransfer` when
available. Caveat recorded in the script header: the CoreI2C path (T21/T20,
`/dev/i2c-1`) is exercised for the first time at first light — M0's ACK
proof used the RTL SCCB master in `camera_probe`, not CoreI2C.### M1 observation channel: camera status → hardware-driven mailboxes (Dec 29, ~21:20)

**Directive:** the operator will not be near the board — the LED3/LED4
first-light readout is unobservable to both of us. Camera state must reach
Linux through the mailbox debug channel instead.

**Design — hardware-driven MBX0/MBX1 (no driver/DT change):**

| Register | New semantics (M1 fabric) |
|---|---|
| `0x10 MBX0` | **CAM_LINK** — RO hardware status; bit0 = sticky training-done |
| `0x14 MBX1` | **CAM_FRAMES** — RO hardware status; FRAME_END count (32-bit, wraps) |
| `0x18–0x20 MBX2..4` | unchanged RW scratch |

Writes to MBX0/MBX1 return OKAY but are ignored (hardware-owned). The
existing sysfs attributes (`mbx0`..`mbx4`) expose the new semantics with
zero driver or device-tree change — reads are what matter. **Semantic
change to remember:** MBX0/MBX1 are no longer general-purpose scratch on
the M1 fabric; regression scripts use MBX2..4.

**Clock-domain crossing (the only tricky part):** `camera_status` runs in
the PIXEL_CLOCK domain (~112.5 MHz, dies with the camera); the counter
slave runs in FABCLK (125 MHz). Two signals cross:

- `cam_link` — fan-out of the sticky `link_up` (already 2FF-synced into the
  pixel domain upstream); quasi-static → 2FF-synced again in the slave.
- `frame_toggle` — a flop that **toggles once per FRAME_END pulse** (pixel
  domain). The slave 2FF-syncs it and XORs the sync stages: every source
  toggle produces exactly one ACLK-wide count pulse. Toggle CDC is robust
  at any frame rate (source toggles are ~50 Hz vs 125 MHz sampling — no
  pulse can be missed), unlike sampling a 1-clock-wide pulse across domains.

**Promotion chain (Tcl):** `camera_status` ports → `IMX477_IF_TOP` ports
(`cam_link`, `frame_toggle`) → `FIC_0_PERIPHERALS` input ports (`CAM_LINK`,
`CAM_FRAME_TOGGLE`) → `MPFS_DISCOVERY_KIT` instance-to-instance wiring.
Non-BIF HDL-core ports promote automatically (same mechanism as the
counter's `IRQ`), so `COUNTER_AXI_SLAVE.tcl` needed no change.

**Sim gate (iverilog, Xeon):** `camera_status` **6/6** (new T4b: toggle
flips on every pulse; reset clears it); counter slave **all pass** (MBX0
tracks `cam_link_i` after 2FF delay; MBX1 counts 3 toggles as 1/2/3;
writes to MBX0/1 OKAY-but-ignored; MBX2..4 scratch write/readback; byte
strobe on MBX2 → 0xCAFE3344). Commit `eacb0da` (7 files, +161/−49).

**Build sequencing note:** `eacb0da` landed *after* the running build's
synth start (20:56), so the fabric being built now (**v1**) does NOT
include the mailbox observation path. v1 is still flashed first — its
value is retiring the CoreI2C unknown (chip-ID read `0x0016` = 0x0477 via
`i2ctransfer`, full `imx477_init.py` run) plus the counter/mailbox
regression. The **v2** rebuild (this commit included) is the one that
produces the M1 verdict: flash → `imx477_init.py` → read `mbx0` (link) and
`mbx1` (frame count rising = frames flowing) — no LEDs required.### Decoder 6.0.0 register map — complete (Dec 29, ~22:35)

The previously-unextracted `0x10`–`0x5c` band, recovered from
`mipicsi2rxdecoderPF.xml` (core_xml_fileset.zip, staging copy on Xeon).
17 registers, 32-bit, base from FIC0 map when connected (M2):

| Offset | Register | Notes |
|---|---|---|
| 0x00 | IP_VER | RO, reset 0x600000 (identity check) |
| 0x04 | Control_Register | RW: bit0 Enable/Disable; bit1 IP Reset (WO) |
| 0x08 | Lane_Config | Num_Of_Lanes[3:0] RO; Max_Num_Of_Lanes[7:4] RO |
| 0x0c | Data_Width | RO (8) |
| 0x10 | Number Of Pixels | config mirror |
| 0x14 | Number of Virtual channels | Number + Max |
| 0x18 | Input Data Inversion | config mirror |
| 0x1c | FIFO size | config mirror |
| 0x20 | Frame resolution | Horizontal + Vertical |
| 0x24 | Global Interrupt Enable | |
| 0x28 | **Interrupt Status** | per-source status |
| 0x2c | **Interrupt Enable** | bits: Frame End, Lanes config Error, SOT Error, **IOD training Failure**, ECC Error, CRC Error, Unsupported Data format |
| 0x30 | **MIPI Clock Status** | diagnostic |
| 0x34 | **LP-HS Transition Cycles** | diagnostic |
| 0x58 | Word Count | |
| 0x5c | MIPI CAM Data Type | |
| 0x60 | MIPI Camera Lanes Configuration | RO (0x4) |

**M2 implications:** once the decoder AXI4-Lite is connected to the FIC0
map (proposed 0x60040000), the interrupt block (0x24/0x28/0x2c) gives
frame-end / SOT / training-failure / CRC / ECC status as plain CSR reads —
a second observation path beyond the M1 hardware mailboxes — and 0x30/0x34
add clock/LP-HS diagnostics. Note the decoder's own IRQ output
(MIPI_INTERRUPT_O, currently marked unused in IMX477_IF_TOP) could drive
MSS_INT_F2M like the counter's IRQ does.### v1 flash + first hardware contact (Dec 29, 23:10-23:50)

**v1 built and flashed.** Chain: SYNTHESIZE rc=0 (21:02), PLACEROUTE rc=0
(22:05), HSS_UPDATE+EXPORT_FPE rc=0 (23:10:38); `.job` 5,820,687 B
(md5 d68444ded0638ecf1d4313a8b9089d70). v2 (mailbox RTL, `eacb0da`)
launched 23:11:46 (tmux `m1build4`, log /tmp/m1_b4.log). v1 flashed via
Thinkpad `flash_board.sh` at 23:14:40: **PROGRAM PASSED / Chain
programming PASSED** (1m45s). Board regression after reboot: counter
monotonic (127 -> 129 over 2 s), mbx2/3/4 round-trip 5/5 PASS.

**CoreI2C path hardware-proven.** First exercise of the fabric CoreI2C
from Linux: `i2ctransfer -y 1 w2@0x1A 0x00 0x16 r2` returned data --
bus 1 (0x40000200) -> CoreI2C 7.2.101 -> T21/T20 LVCMOS18 -> J11 pins
13/14 -> sensor ACK + read. The M0 probe had used the RTL SCCB master;
this confirms the CoreI2C instantiation, clocking (7.2.101, 30 kHz),
pads, and J11 SCCB wiring all work.

**Sensor discovery: the camera is an IMX378, not an IMX477.** Chip-ID
reads returned **0x0378** (stable 3/3 + individual-byte reads:
0x0016=0x03, 0x0017=0x78) = `IMX378_CHIP_ID` (imx477_rpi.c:38), not
`IMX477_CHIP_ID` 0x0477. The rpi driver family supports both sensors:
shared mode tables; the imx378 compatible adds `imx378_regs[]`
(0x3e35=01, 0x4421=08, 0x3ff9=00) applied after the common table. The
init script was made sensor-aware (detect ID -> apply extras; `8fad4cf`).
Open question for M1 verdict interpretation: the shared 2028x1080 mode
table comes from IMX477 silicon; if IMX378 does not honor it, frames may
not flow -- the board power cycle is the sensor reset path, and
IMX378-specific tables would be the fallback (rpi driver has none, so
this would mean sourcing them elsewhere).

**smbus 1.1 on the board is SMBus-framed.** Its
`write_i2c_block_data(addr, cmd, [vals])` performs an SMBus block write
(inserts cmd+count bytes) -- wrong framing for the raw SCCB triplet, and
smbus 1.1 exposes no raw multi-byte I2C write. `write_reg` now shells
i2ctransfer (the proven path); note an exploratory smbus block-write test
did put one mis-framed burst on the sensor bus (bytes 03 03 00 16 00 ->
likely reg 0x0303=0x00 + dangling bytes) -- benign at worst, and the
full init overwrite + any future power cycle clears it.

**Init run: SUCCESS.** `chip ID OK: 0x0378 -> IMX378 (+3 extra regs)`,
410 registers written (308 common + 3 extra + 97 mode + 2 DPC) +
0x0100=1 stream-on, rc=0 (commit `5785a2c`). The sensor is configured
for 2028x1080@50fps RAW8, 2-lane, 450 Mbps/lane and should be emitting
MIPI traffic -- not observable on the v1 fabric (no cam2mbx wiring).

**Next:** v2 build completes (~02:20 est) -> flash -> re-init -> read
mbx0 (CAM_LINK) / mbx1 (CAM_FRAMES) -> M1 verdict. If mbx1 counts
frames: full RX chain proven end to end. If mbx0=0: training/polarity
investigation (P/N swap per PDC note). If mbx0=1 but mbx1=0: mode-table
suspect (IMX378 honoring question above).### M1 v2 verdict + cam_io_swap: runtime polarity exploration (Dec 30, 01:24-01:40)

**v2 flashed and judged.** v2 `.job` (md5 21832c49cb13b058c10572d112176b34,
5,820,910 B) flashed 01:27:17 — PROGRAM PASSED (1m35s); build-3 recovery
image snapshotted on the Thinkpad first (190caca6…). Post-reboot regression
PASS (counter 122→124/2 s, mbx2 round-trip). Init: chip ID 0x0378 → IMX378,
410 writes + stream-on, rc=0.

**Verdict: sensor side proven, fabric RX side dark.**
- `mbx0` CAM_LINK = 0 — training-done never latched (sticky).
- `mbx1` CAM_FRAMES = 1 → 1 over 3 s — one FRAME_END at boot (decoder
  reset glitch or a frame during the v1-era streaming boot window), then
  nothing while the sensor reports streaming.
- **SCCB readback 12/12 OK** (two "mismatches" were case only: 0xc4/0x6c):
  0x0100=0x01 streaming, 0x0136=0x18, IMX378 extras 0x3E35/0x4421/0x3FF9,
  mode regs 0x0342-44 + 0x3F57, DPC 0x0B05/06. The sensor accepted the
  whole shared table → configuration is not the problem.

**Suspect ranking:** (1) J11 P/N assignment — the UG Table 7-5 lists each
pair ambiguously ("RX_x or RX_y"); the PDC header documented exactly this
fallback ("if lane training never completes while the sensor streams, swap
every P/N assignment and rebuild"); (2) lane order (lane0↔lane1); (3) rate
/PLL semantics of the shared table on IMX378 silicon; (4) dead XCLK (low —
I2C works, which usually implies the input clock is alive).

**cam_io_swap (e7d54f4):** instead of ~2.5 h blind rebuilds per hypothesis,
a combinational mux between the KIT pad ports and CAM_IOD_TIP_TOP RX
inputs, ctrl = mbx3[3:0] (pair0 P/N, pair1 P/N, clock P/N, lane order;
reset 0 = PDC assignment → no behavior change until written). Counter
slave gains `cam_io_ctrl_o`; Tcl wiring mirrors the cam_link pattern
(FIC_0_PERIPHERALS → KIT → IMX477_IF_TOP). No driver/DT change — mbx3 is
already sysfs RW. **Semantics change: mbx3 is CAM_IO_CTRL on M1 debug
fabrics** (mbx2/mbx4 stay scratch; board test script now writes 0x0 to
mbx3). Sims: cam_io_swap 16/16 ctrl combinations PASS (found + fixed a
lane-swap bit-reversal bug in review: `{rxd[0], rxd[1]}`, not
`{rxd[1], rxd[0]}`); counter_axi_slave ALL PASS (Test 10: ctrl tracks +
clears).

**v3 building** (launched 01:38:50, tmux m1build5, /tmp/m1_b5.log; project
archived first — stale-project trap). Next on BUILD-OK (~03:50): flash →
regression + init → `m1_polarity_sweep.sh` (mbx3 = 0..15, ~5 s each,
report mbx0 + frame delta per combo) → winning ctrl → M1 verdict. If no
combo trains: suspects (3)/(4) — IMX378-specific table research or XCLK
investigation.
**v3 fail 1 + restart (01:39-01:52).** First v3 run died in generation:
`sd_instantiate_hdl_core {cam_io_swap}` failed (IF_TOP line 130). Libero
had *read* cam_io_swap.v (both import passes logged) but **silently created
no HDL core for it** — cores appeared for all five other HDL modules
(APB_ARBITER, APB_PASS_THROUGH, counter_axi_slave, debug_slave,
camera_status) with no error attached to the skip. Prime suspect: the
lane-swap net initializers (`wire [1:0] rx_p_s = ctrl[3] ? {rxd_i[0],
rxd_i[1]} : rxd_i;`) — iverilog accepts ternary+concat net initializers,
Liberos core generator apparently does not. Fix: rewrote cam_io_swap.v in
conservative style (plain declarations + assigns, trimmed comments;
fd26194), sim re-verified 16/16 PASS, failed project archived
(MPFS_DISCOVERY_v3_fail1), chain restarted 01:52 (fresh log).
Lesson candidate: keep hand-written RTL in styles the Libero core
generator has proven with (camera_status/counter_axi_slave style).
**v3 fail 2 + real root cause (01:48-01:55).** Restart with conservative
Verilog (fd26194) failed identically (IF_TOP line 130; no cam_io_swap core
in the creation list) — so style was NOT the cause. Real root cause:
`sd_instantiate_hdl_core` only sees HDL cores registered via
`create_hdl_core` in a component Tcl sourced from
MPFS_DISCOVERY_KIT_recursive.tcl (the CAMERA_STATUS.tcl pattern).
cam_io_swap had the hdl_source.tcl import but no component Tcl and no
source line — Libero read the file, silently created no core, and the
instantiation failed. Fix: components/CAM_IO_SWAP.tcl (create_hdl_core,
plain IO core, no BIF) + `source components/CAM_IO_SWAP.tcl` after
CAMERA_STATUS in the recursive script. The fd26194 style rewrite is kept
(equivalent, sim-verified 16/16). Lesson: a new HDL module needs THREE
registrations — hdl_source.tcl import, components/<NAME>.tcl with
create_hdl_core, and the recursive-script source line.### M1 v3 fail 3 + v4: the PAD rule, mux reverted, P/N swap per playbook (Dec 30, 01:53-02:05)

**v3 fail 3 (01:53).** With the core registered (fb67656), generation
advanced past core creation ("Core has been created successfully from
'cam_io_swap' HDL module" - the registration fix worked) but SmartDesign
then rejected the mux placement:

> Error: Non PAD pin 'CAM_IO_SWAP:clk_n_i' is not allowed to connect to
> top level PAD port. (IF_TOP line 149)

**The rule is structural, not a placement detail.** A top-level PAD port
can only terminate at IO-type pins - the IOD core's RXD/RX_CLK pins
qualify (that is why v1/v2 wired straight through). A plain HDL core's
pins are fabric pins and can never receive a pad port. Moving the mux
inside CAM_IOD_TIP_TOP does not help: its RXD/RX_CLK ports are themselves
`port_is_pad {1}`, so the same rejection applies one level down. There is
no legal fabric location between the J11 pads and the IOD.

**Decision: revert the mux, follow the playbook.** `git revert` of
e7d54f4/fd26194/fb67656 (c48ea39); `git diff e7d54f4~1..HEAD --
script_support/` verified empty - tree is byte-identical to the proven v2
state. mbx3 reverts to plain scratch (board test script's mbx3=0 write is
harmless either way). Then swapped **every P/N assignment** in
MPFS_DISCOVERY_MIPI_CAM.pdc as v4: RXD[0] C11<->B11 (RXD_N[0]), RXD[1]
B10<->A10 (RXD_N[1]), CLK_P A12<->B12 (CLK_N). Lane order deliberately
NOT swapped - one hypothesis per rebuild; if v4 fails, the next rebuild is
the lane-order swap.

**Noted for M2:** the decoder's AXI4-Lite is tied to GND, so Control
Register (0x04) Enable can never be written. If v4 trains but FRAME_END
still never fires (mbx1 frozen while mbx0=1), decoder enable is the prime
suspect and the AXI must be brought out to a FIC slave - the 0x60030000
DEBUG_SLAVE aperture is the natural home.

**Build-log corrections:** the fail-1/fail-2 entries above blamed Verilog
style for the silent core-skip; the real cause was the missing
create_hdl_core registration (fail 2 entry). The style rewrite was kept
until the revert; both lessons stand: (1) a new HDL module needs three
registrations - hdl_source.tcl import, components/<NAME>.tcl with
create_hdl_core, recursive-script source line; (2) pad-level wiring
changes are PDC+rebuild territory - no fabric mux is legal there.### M1 v4 P&R failure: pair polarity is tool-locked — P/N was never the blocker (Dec 30, 02:05-02:30)

**v4 (full P/N swap) failed at P&R** — GATE2-FAIL, 30× `PDCPF-13: Illegal or
Invalid assignment to Package pin` (6 pins × 5 tool passes): every swapped
ball rejected. Synthesis was clean (P&R is where IO legality is checked).

**The paradox, resolved by log comparison.** v1/v2 logs show the *same six
balls* with the original pairing reading `MIPI_CAM.pdc ... 0 error(s)` on
every tool pass (10 reads in m1_b4.log); v4 reads `6 error(s)`. Archived
projects confirm both PDCs were really in their builds (v1/v2 projects carry
the original mapping; not a stale-project artifact). Same ball set, same
io_std, same bank — legality flipped per ball, tracking the P/N role:

| Ball | v2 role (LEGAL) | v4 role (ILLEGAL) |
|---|---|---|
| C11 | RXD[0] (P) | RXD_N[0] (N) |
| B11 | RXD_N[0] (N) | RXD[0] (P) |
| B10 | RXD[1] (P) | RXD_N[1] (N) |
| A10 | RXD_N[1] (N) | RXD[1] (P) |
| A12 | CLK_P | CLK_N |
| B12 | CLK_N | CLK_P |

**Interpretation:** the package/IOD fixes each differential pair's polarity —
C11/B10/A12 are P-side balls, B11/A10/B12 are N-side balls, and the IOD RX
primitive's P/N inputs map to them hard. The "swap every P/N and rebuild"
playbook is physically unrealizable in this IOD configuration.

**Two consequences:**
1. **v2's P/N assignment was correct** — it is the only legal mapping, and
   Microchip designed J11 to match the IOD. P/N polarity is NOT the M1
   blocker; the UG's "RX_x or RX_y" ambiguity resolves to pair identity
   (yes) vs polarity (no). PDC header rewritten with the finding; swap
   reverted (`git revert` of 8f9d1c8).
2. **mbx0=0 is ambiguous.** camera_status and the training-done sync flops
   live in the *pixel-clock domain* (RX_CLK_G → PF_CCC_C1 → 112.5 MHz). If
   the clock lane or the pixel PLL is dead, the observation path itself is
   dead — mbx0=0 could mean "observation dark", not "training incomplete".
   (mbx1=1-at-boot is consistent with a brief RX_CLK_G window during sensor
   init before it collapsed, or a reset glitch.)

**Next: v5 diagnostic instrumentation build** (all fabric-side, downstream of
the IOD — legal placement): FABCLK-domain observation of RX_CLK_G (edge
counter → mbx2), PF_CCC_C1 PLL lock, IOD CLK_TRAIN_DONE/CLK_TRAIN_ERROR, and
per-lane TRAINING_DONE (new wrapper outputs), packed into mbx0 bits 1-6
alongside the sticky link bit. One build then discriminates: clock lane dead
vs PLL unlocked (rate mismatch) vs per-lane training failure vs all-alive
(decoder/enable territory). Board stays on v2 fabric meanwhile (v4 never
flashed — no .job produced).### M1 v5: diagnostic instrumentation — seeing the whole signal chain from the FABCLK domain (Dec 30, 02:30)

**Why:** the v4 experiment proved P/N polarity is tool-locked (v2's mapping is
the only legal one), so polarity is off the suspect list. But mbx0=0 is
*ambiguous*: camera_status and the training-done capture flop (DFN1_2) live in
domains fed by RX_CLK_G / PF_CCC_C1 — if the clock lane or the pixel PLL is
dead, the observation path itself is dark and mbx0=0 means "observation dead",
not "training incomplete". We were debugging blind. v5 adds FABCLK-domain
observation of every stage between the connector and the decoder.

**What is observed** (all fabric-side, downstream of the IOD — legal placement
per the v3 PAD-rule lesson; nothing touches pads or IOD internals):

| Source pin | cam_status bit | mbx0 bit | Meaning |
|---|---|---|---|
| `CAM_IOD_0:RX_CLK_G` | [0] | 1 | recovered clock lane level (2FF'd; edge-counted) |
| `PF_CCC_C1_0:PLL_LOCK_0` | [1] | 2 | pixel PLL lock (rate-correctness proxy) |
| `CAM_IOD_0:CLK_TRAIN_ERROR` | [2] | 3 | IOD clock-lane training error (was `mark_unused`) |
| `CAM_IOD_0:CLK_TRAIN_DONE` | [3] | 4 | IOD clock-lane training done (was `mark_unused`) |
| `CAM_IOD_0:L1_TRAIN_DONE` | [4] | 5 | lane-1 bit-alignment training (new wrapper output) |
| `CAM_IOD_0:L0_TRAIN_DONE` | [5] | 6 | lane-0 bit-alignment training (new wrapper output) |
| (sticky aggregate) | — | 0 | link (unchanged semantics) |

- **MBX0** = `{25'd0, stat_sync[5:0], cam_link_sync}` — bit0 keeps the old
  sticky-link meaning; bits[6:1] are the live diagnostic snapshot.
- **MBX2** (was RW scratch) = **RO RX_CLK_G edge counter** (24-bit, 2FF-synced
  rxclk, XOR edge-detected, full rate). Alive → wraps fast (reads differ);
  dead → frozen. MBX3/MBX4 remain RW scratch.
- Routing: wrapper gains `L0_TRAIN_DONE`/`L1_TRAIN_DONE` OUT ports (tapped
  onto the existing AND2_1:A/B nets); IF_TOP gains a `cam_status[5:0]` OUT bus
  (bits 0/1 join the existing RX_CLK_G and PLL_LOCK_0 nets; bits 2-5 new
  nets); FIC gains `CAM_STATUS[5:0]` IN; KIT wires IF_TOP→FIC; counter slave
  syncs and packs.

**A sim-caught bug worth remembering:** the first cut prescaled the edge
counter by 64 (`rxclk_div == 0` gating). The TB's exact 4-cycle toggle period
phase-locked against the 64-cycle prescaler → deterministic aliasing → count
stuck at 0 (Test 10 FAIL). Hardware's 56.25 vs 125 MHz would drift, but the
prescaler bought nothing: full-rate counting discriminates alive/dead just as
well (alive = fast wrap, dead = frozen) with no phase risk. Prescaler removed;
Test 10 then passed (301 counts / 300 toggles), full TB 10/10, camera_status
TB 6/6 regression.

**Board verdict matrix** (`/root/m1_board_test_v3.sh`, staged): one readout
discriminates five failure stages —
1. mbx2 frozen → clock lane dead (sensor not emitting HS / XCLK / IOD path).
2. mbx2 alive + pll_lock=0 → rate mismatch (sensor ≠ 450 Mbps/lane).
3. pll_lock=1 + clk_train_done=0 → IOD clock-training stage failing.
4. clk trained + l0/l1=0 → per-lane bit-alignment failing.
5. link=1 + frames delta=0 → decoder/enable/data-type territory;
   link=1 + frames>0 → **M1 complete, streaming**.

Build: v5 (`f49888f`), stale-project trap honored (v4 project archived as
`MPFS_DISCOVERY_v4_fail_pnr`, log preserved as `/tmp/m1_b5.log.fail4`).
Board stays on v2 fabric until v5 flashes.
**v5 generation failure -> v5.1 (scalar ports).** First v5 attempt (f49888f)
died at generation in 46 s: `sd_connect_pins` rejects top-level bus-port slice
notation -- `cam_status[0]` on the RX_CLK_G net line failed with `Parameter
'to' is missing or has invalid value` (IF_TOP.tcl:145). `sd_create_pin_slices`
has precedent only for instance pins (mipi_ip_0:TRAINING_DONE_I), not
top-level ports. Fix: the six diagnostic signals go scalar end-to-end --
IF_TOP six OUT scalars (rxclk_obs, pll_lock_obs, clk_train_err,
clk_train_done, l1_train_done, l0_train_done), FIC six IN scalars, KIT six
scalar wires; the counter slave takes six scalar inputs and packs them
internally (`wire [5:0] cam_status = {...}`), so the sync / edge-counter /
mbx0-pack logic is unchanged. Sims: TB 10/10 + camera_status 6/6 (v5.1,
5c11879). Lesson recorded in the fabric-programming skill. Rebuild launched
(stale-project trap honored: v5 project archived as MPFS_DISCOVERY_v5_fail_gen,
log preserved as /tmp/m1_b5.log.fail5).
## 2026-12-30 — v5.1 diagnostic fabric: flash, verdict, and the sensor-side dead end (temperature probe)

**Flash:** v5.1 fabric (`.job` 5,819,676 B, md5 `5692ded230d880679c88cb4240f4b751`) staged Xeon → Thinkpad, `flash_board.sh` → **PROGRAM PASSED**. Board rebooted; SSH back.

**Regression:** counter incrementing (38→40); mbx3 round-trip `0x12345678` ✓. (Board-script bug fixed en route: sysfs returns hex, so the comparison is now numeric — `[ "$((m3))" -eq 305419896 ]`.)

**Init:** IMX378 detected (chip ID `0x0378`), 410 writes + stream-on, rc=0; `0x0100=1` sticks.

**Verdict matrix (`m1_board_test_v3.sh`):**
- `mbx0 = 0x00000000` → link=0 and **all six diagnostic bits 0**: rxclk=0, pll_lock=0, clk_train_err=0, clk_train_done=0, l0_train_done=0, l1_train_done=0.
- `mbx1 = 0` (no frames).
- **`mbx2 = 0` → frozen: RX_CLK_G never toggled. The clock lane is dead.**

**Interpretation:** the v5.1 instrumentation did its job — the "mbx0=0" ambiguity from v2 is resolved: this is *not* "training incomplete", it is **no clock recovery at all**. Pixel PLL unlocked (consequence), training held in reset (`TRAINING_RESETN = TRNG_RST_N ∧ PLL_LOCK`, chain verified in Tcl), data-lane training never ran. One coherent story: **the IOD receives zero HS activity on the clock pair.**

**Fabric-side eliminations (all verified, no rebuild):**
- Reset chain: `CLOCKS_AND_RESETS_0:RESETN_FIC_0_CLK` drives ARST_N, TRNG_RST_N and the FIC ARESETN (`MPFS_DISCOVERY_KIT.tcl:243`) — the IOD is not held in reset; MSS reset is high after boot.
- IOD config (`PF_IOD_GENERIC_RX_C0.tcl`): `RX_CLK_DIFFERENTIAL:true`, `RX_CLK_SOURCE:HS_IO_CLK`, `RX_MIPI_MODE:true`, `RX_ENABLED:true`, `DATA_RATE:450`, `IO_NUMBER:2`, `RX_DATA_DIFFERENTIAL:true` — a faithful 2-lane adaptation of the kit configuration.
- Init sequence: faithful to the rpi imx477 driver. The driver's `get_mode_table()` switches on **format code** (12-bit vs 10-bit), not chip ID — IMX378 and IMX477 share the mode tables; chip ID only adds the 3 extra regs (`0x3e35=01`, `0x4421=08`, `0x3ff9=00`). Our init = common (308) + extra (3) + mode_2028x1080 (97) + DPC (`0x0b05/0x0b06`) + `0x0100=1`; trigger regs correctly skipped (trigger_mode=0); this driver version has no DPHY_CTRL writes.

**Sensor-side probe — built-in temperature sensor (decisive):** the IMX378/IMX477 has a built-in die temperature sensor at register **0x013a** (int8; libcamera's `cam_helper_imx477.cpp` reads it live during streaming; community-confirmed that a direct I²C read returns the same value the IPA sees, e.g. `0x34` = 52 °C). `0x013a` is *not* in our init tables, so reading `0x00` means "never updated".
- Read: chip ID `0x0378` ✓, mode `0x01` ✓, **temperature `0x013a` = `0x00`**.
- A capturing sensor at room temperature reads ≈ `0x14`–`0x1E` (20–30 °C). **`0x00` = the pixel/ADC domain never ran = VTCK dead = the sensor's internal clocks are not running.** This eliminates every "sensor is fine, fabric is wrong" theory — wiring, polarity and IOD config are moot if the sensor is not running internally.

**Root-cause analysis — INCK:** per the IMX378 datasheet, both PLLs (VTCK for pixel processing, OPCK for MIPI) derive from **INCK, an external input clock of 6–27 MHz** (OPCK VCO 1200–2100 MHz; phase-comparator input 6–12 MHz). The startup sequence requires VANA → CCI → **INCK** → Streaming. The J11 pinout (build spec §2.2, kit UG Table 7-5) has **no clock pin** — only GND×4, three diff pairs, CAM_EN (Y14), CAM_GPIO (Y17, spare), I2C (T21/T20) and 3.3 V (pin 15). Third-party IMX378 designs (Khadas, NXP i.MX8MP) all have the **host supply xvclk (24 MHz)**; Raspberry Pi–brand camera modules are self-clocked from an on-board oscillator (the RPi CSI connector carries no clock). **If the bench module expects a host-supplied INCK, J11 physically cannot provide it** — the sensor powers up, CCI works, but the PLLs never run: exactly the observed symptom set (I²C alive, temperature `0x00`, no MIPI output).

**Module identity — the open question (user knowledge):** the bench camera is IMX378 silicon (not the RPi HQ IMX477). Candidates:
- **(a)** a self-clocked RPi-compatible module (Arducam IMX378 — V2-like form factor, 22-pin TOP-contact connector + adapter, `dtoverlay=imx378`, libcamera-supported; or an RPi HQ IMX477) → it should self-clock → then the suspects are cable seating/orientation (Arducam's own docs call contact misalignment "the most common cause of connection issues"; top- vs bottom-contact) or a faulty module.
- **(b)** a bare/industrial IMX378 board expecting a host INCK → **hardware-incompatible with J11** (no clock pin exists) → the fix is a camera swap; the original target, an RPi HQ (IMX477), is self-clocked and would work.

**Deferred note — data type:** `mode_2028x1080` lives in the driver's `supported_modes_12bit` list → the sensor outputs **RAW12** in this mode, while our decoder is configured for **RAW8**. This does not affect the clock lane or link training (data-type-independent), but after the clock issue is fixed the decoder must accept RAW12 — or an 8-bit mode table must be sourced (the IMX378 datasheet lists RAW12/10/8 + COMP8 output support; the rpi driver has no 8-bit mode list).

**Status:** M1 remains blocked — not on the fabric side (reset chain, IOD config and the observation path are all verified healthy) but on **the sensor producing nothing internally**. Blocked on module identity; no fabric change is justified until that is resolved.---

## Addendum: decoder data width — correcting the RAW12 deferred note (Dec 30, 2026)

The verdict section deferred a format mismatch: the 2028×1080 mode emits RAW12
(rpi driver `supported_modes_12bit`; Arducam lists it as RAW12) while the
decoder was configured `G_DATAWIDTH_MAX:8`. The integration comment claiming
"6.0.0 choices enumerate 6/7/8-bit support" was WRONG — it generalized the help
text of the value `8` alone. The full `Choice_MAX_DataWidth` list, verified in
the staged 6.0.0 core XML (`mipicsi2rxdecoderPF.xml`; XML default is 10):

| G_DATAWIDTH_MAX | supports |
|---|---|
| 8  | 6, 7, 8 bits |
| 10 | 6, 7, 8, 10 bits |
| 16 | 6, 7, 8, 10, 12, 14, 16 bits |
| 24 | 6, 7, 8, 10, 12, 14, 16, 20, 24 bits |
| 32 | 6, 7, 8, 10, 12, 14, 16, 20, 24, 28 bits |

There is no standalone `12` option. **RAW12 → `G_DATAWIDTH_MAX:16`; RAW10 →
`10`.** The mismatch is therefore fixable with a one-parameter change — but the
pixel bus width is `G_DATAWIDTH_MAX`-dependent (the XML binds `DATA_PXL0_O` and
siblings as `left = G_DATAWIDTH_MAX - 1`, dependent resolve), so widening 8→16
changes every downstream bus width: audit `CAM_IOD_TIP_TOP` / `IMX477_IF_TOP` /
kit wiring before the rebuild (same propagation class as the v5 bus→scalar
lesson).

Status quo: no change now — the sensor clock is the blocker. When the link is
alive, reconfigure the decoder to match the sensor's actual output format
(RAW12 → 16 for the 2028×1080 mode) in the same rebuild. No 8-bit mode table
exists in any staged source (rpi driver: 12-bit lists + a single 10-bit mode,
1332×990; Radxa BSP: RAW10, 4-lane), so matching the decoder UP to the sensor
is the only path — and it applies equally to an IMX477 swap (same driver, same
RAW12 mode lists).---

## Correction: camera is a self-clocked RPi HQ form-factor module — INCK hypothesis retracted (Dec 30, 2026)

The operator confirmed the module is a Raspberry Pi HQ Camera (v1.0). This
retracts the leading hypothesis in the v5.1 verdict section (missing external
INCK):

- **RPi form-factor camera modules are self-clocked.** They carry an on-board
  crystal/oscillator, and the RPi CSI connector does not carry a reference
  clock to the camera. The rpi driver's `devm_clk_get`/`clk_prepare_enable`
  24 MHz `xclk` is a *declared* fixed clock (DT `clock-frequency`); on RPi it
  is a software no-op, and the `clk_get_rate != 24 MHz` guard merely reads the
  declared frequency. J11 having no camera clock pin is therefore not a
  defect — a self-clocked module needs none. The "host-clock module →
  J11-incompatible → camera swap" branch is void.

- **Init sequence verified faithful.** `scripts/imx477_init.py` write order
  (common → IMX378 extra → mode → DPC → stream-on) matches the driver's
  `imx477_start_streaming` exactly; the driver's only additional step is
  `__v4l2_ctrl_handler_setup` (user exposure/gain V4L2 controls — not a
  capture-domain start). Not a configuration gap.

- **Chip-ID anomaly (unresolved).** The silicon consistently reads
  `0x0016`/`0x0017` = `0x0378` = **IMX378** (verified via r2, r1@0x0016,
  r1@0x0017). An official HQ Camera is **IMX477 = 0x0477**. This module is
  therefore likely an IMX378-based compatible/clone rather than a genuine
  IMX477 HQ. This does not change the self-clocking conclusion, but it is
  relevant to module quality/reliability and to the init's extra-reg path.

- **Re-oriented diagnosis (leading hypothesis, pending physical check).** The
  sensor is not capturing internally: die temperature `0x013a` is frozen at
  `0x00` over 5 reads (that register only updates during an exposure) and MIPI
  is zero — despite power present (SCCB alive), faithful config, and stream-on
  (`0x0100=1`) sticky. For a self-clocked module, "I2C/SCCB alive + capture
  domain dead" narrows to module-internal hardware:
  - **Crystal not oscillating** (best fit): SCCB/I2C is master-clocked so it
    works regardless; the pixel array + PLLs need the crystal.
  - **Analog/pixel power rail** not enabled or current-starved (J11 3.3 V /
    CAM_EN path).
  - **Defective / clone module** (consistent with the chip-ID anomaly).
  Ribbon seating is less likely (I2C + power working implies the module is
  powered, and its crystal is on the module — seating would not freeze the
  internal die temp), but remains a cheap check.

- **Next step:** remote probing is exhausted; the evidence points at the
  module. Physical: reseat the ribbon (verify orientation), check the
  label/brand and whether a crystal is present, or swap in a known-good camera
  (fastest discriminator). The decoder widening (`G_DATAWIDTH_MAX:16` for
  RAW12) stays queued for when a link is alive.---

## OV5647 swap: link alive through the damaged cable — full MIPI training; M2 target corrected to RAW10; DDR carve-out resolved (Dec 30, 2026)

**Bench change (user):** RPi Camera Module V1.3 (OmniVision OV5647, SCCB 0x36) replaced the
IMX378/IMX477 module on J11. The visibly damaged 15-15 FPC was deliberately kept in place as
the controlled variable.

**SCCB:** chip ID read `0x5647` first try (`w2@0x36 0x300A` -> `0x56`, `0x300B` -> `0x47`).
The control side was never the problem.

**Init:** generated from mainline `drivers/media/i2c/ov5647.c` — `scripts/gen_ov5647_init.py`
parses the driver's register tables verbatim (oe_enable 3 + common 51 + 5MP mode 33 = 90
writes, plus VC0 RMW at 0x4814 — board read `0x2a`, already VC0 — and the standby check;
script reports `DONE: 93 plain writes + VC/standby ops`). FULL 2592x1944 RAW10 mode:
hts 2844, vts 0x7b0 (1968), pixel_rate 87.5 MHz, link freq 218.75 MHz -> **437.5 Mbps/lane**
— 2.8% from the fabric's DATA_RATE:450 tuning, so a frozen mbx2 could only mean cable and a
climbing one could only mean cable-works. Stream ordering per the driver: oe_enable ->
stream_stop (LP-11) -> common -> mode -> 0x4800=0x24 -> standby on -> VC0 -> 0x4800=0x04
(continuous HS clock) -> 0x4202=0x00 -> 0x300d=0x00.

**Mailbox verdict (v5.1 fabric, unchanged):**

| Signal | IMX378 module (v5.1) | OV5647 (this test) |
|---|---|---|
| mbx0 | 0x00000000 | 0x00000077 |
| mbx1 frames | 0 | 1323 -> 1340 -> 1356 (+16/s) |
| mbx2 rxclk | 0 frozen | climbing ~600k edges/sample |

mbx0 bit order verified against the `counter_axi_slave.v` header comment: bit0 sticky link=1,
bit1 rxclk level=1, bit2 pll_lock=1, bit3 clk_train_err=**0** (clear), bit4 clk_train_done=1,
bit5 l1_train_done=1, bit6 l0_train_done=1. The 0x75/0x77 alternation differs only in bit1
(rxclk level sampled at two phases) — independent proof the clock toggles. **Full MIPI
training on both data lanes at 437.5 Mbps/lane.**

**Verdict: PASS.** The damaged ribbon carries clock + both data lanes; the old IMX378 module's
dead clock lane was a module defect. Cable / fabric / IOD 450 tuning / mailbox observer all
exonerated. ~16 fps measured matches the FULL-mode design rate: 87.5 Mpx/s / (2844 x 1968)
= 15.63 fps. mbx2 stays non-monotonic across reads (toggle-CDC aliasing at this rate) —
presence-only signal; mbx1 is the clean rate signal. Still streaming at a later check with no
re-init (mbx1 0x9525 -> 0x9536, +17/s).

**Notable:** FRAME_END pulses at exactly the mode's frame rate while the decoder's AXI4-Lite
is tied to GND — the decoder self-frames from the MIPI stream headers. CSR 0x20 (frame
resolution) is therefore probably not on the critical path for capture; verify word-count
behavior in M2 rather than assuming a CSR write is required.

**Sampling requirement (road-watch use case):** 70 mph = 102.7 ft/s; the "a frame every
7.5 ft" rule => **13.7 fps required** (not 42 — an earlier 0.24 s figure was 24.6 ft = 7.5
*m*, a ft/m slip). FULL 5MP at 15.6 fps => frame every 6.6 ft => **~4.6 frames in the 30-ft
window** vs 2 required — met with ~30% margin; spacing only reaches 7.5 ft above ~80 mph.
**Stay on FULL 5MP** for ID detail at 50 ft (~51 px/ft). The 1080p mode (hts 2416, vts 0x450,
same pixel_rate + link rate) would give ~32.8 fps with no fabric retune, if ever needed.

**Decoder M2 target corrected:** OV5647 emits RAW10 => `G_DATAWIDTH_MAX:10` (per the
data-width addendum: RAW10 -> 10; the earlier "RAW12 -> 16" applied to the IMX mode lists,
now moot — that module is parked). Full 6.0.0 parameter census confirmed: G_FORMAT,
G_NUM_LANES, G_MAX_LANES, G_NUM_OF_PIXELS, G_DATAWIDTH_MAX, G_FIFO_SIZE, G_TD_LANES,
G_INPUT_DATA_INVERT, G_DYNAMIC_LANES_EN — **no hardword for resolution or data type**.
Frame resolution (CSR 0x20) and data type (0x5c) live only behind AXI4-Lite, currently tied
to GND. M2 bring-up checks: `DATA_TYPE_O` should read 0x2B (RAW10) and `WORD_COUNT_O` should
be 3240 bytes/line (2592 px x 10 bpp / 8) — both are decoder output ports, currently marked
unused, and both can ride the existing mailbox path as diagnostics.

**§6.2 DDR target — resolved (board /proc/iomem + DT, Dec 30):**
- Kernel System RAM, 32-bit reachable: 0x80000000-0x83ffffff (64 MB, kernel + reserves) and
  **0x8a000000-0x91ffffff (128 MB, mostly free — only 20 KB reserved at 0x8bff7000)**.
- The three udmabuf regions are NOT System RAM: buffer@88000000 sits in an unlisted gap;
  c4000000-c9ffffff is bare "Reserved". The spec's warning is confirmed — avoid them.
- High region 0x1022000000-0x103fbfffff is 40-bit — unreachable from 32-bit fabric masters.
- **Chosen capture carve-out: 0x90000000, 16 MB** (frame = 6.0 MB, double-buffer + slack),
  to be added as a reserved-memory node in meta-tkemp DT so the kernel never allocates it.
- Fabric->DDR is architecturally confirmed (MSS TRM §3.11.9.2 "Accessing DDR Memory from
  Fabric"; FIC table: FIC0/FIC1 each carry a fabric-master -> MSS-slave half, FIC2 is
  fabric-master -> non-cached DDR only) and **already wired in this design**: kit top
  `FIC_0_PERIPHERALS_0:AXI4mmaster0 -> MSS_WRAPPER_0:FIC_0_AXI4_INITIATOR`, with the
  reference DMA (DMA_CONTROLLER + DMA_INITIATOR interconnect) riding it. The capture core
  becomes one more master on that interconnect. MSS_WRAPPER also exposes FIC1/FIC2 ports
  (unused) as fallback paths.
- Cache note: 0x90000000 is in the cached 32-bit DDR range; CPU reads of captured frames
  need cache invalidation or a non-cached mapping (M2 software detail).

**Artifacts:** `scripts/ov5647_init.py` (generated, 229 lines) + `scripts/gen_ov5647_init.py`
(auditable parser). Board copy: /root/ov5647_init.py.

**Next (M2):** (1) decoder reconfig `G_DATAWIDTH_MAX:10` + pixel-validity taps
(DATA_TYPE_O / WORD_COUNT_O -> spare mbx0 bits, no new registers or driver changes) as a
diagnostic build; (2) then the stream->DDR capture core per §6.1 —
`hdl/AXI4_STREAM_DATA_GENERATOR/` is available as TB stimulus, and `counter_axi_slave_burst_tb.v`
shows the burst-capable slave pattern the capture path should mirror.---

## M2 pixel-validity diagnostic: decoder parses OV5647 RAW10 end-to-end — word count 3240, data type 0x2B on hardware (Dec 30, 2026)

**Change (commit `33bdd61`):** decoder `G_DATAWIDTH_MAX:8 -> 10` (RAW10); decoder
packet-header outputs `DATA_TYPE_O[7:0]` / `WORD_COUNT_O[15:0]` un-marked-unused and
tapped into MBX0 bits [14:7] / [30:15] via whole-bus ports (no pin slicing — the v5
lesson) IMX477_IF_TOP -> FIC_0_PERIPHERALS -> counter_axi_slave. MBX0 bits [6:0]
unchanged — backward compatible with every board script and observer. counter_axi_slave
TB Test 11 added; iverilog gate: ALL TESTS PASSED (11/11) + burst regression passed,
lint silent.

**Build:** gated chain, all stages rc=0 — synth 12:05->12:13, P&R 12:13->13:38 (85 min,
16 multi-pass iterations; the router worked harder on the RAW10 netlist and closed
clean), FPE 13:38->14:47 (69 min). `.job` 5,820,523 B md5
`090e330ddf689bbf6ac373ee3680c224`. v5.1 project archived as
`MPFS_DISCOVERY_m1_v5_1_done`; ThinkPad recovery copy kept as
`~/fpga/MPFS_DISCOVERY_v5_1.job`. Flash: PROGRAM PASSED / Chain programming PASSED
(1 m 42 s); fabric digest `9212bff2...`.

**Board verdict — PASS.** After reboot the link retrained by itself (the sensor kept
streaming through the flash — never power-cycled; IOD AUTO_RE_TRAINING did the work
unattended). The pre-init mailbox already showed the verdict:

| Read | mbx0 | mbx1 | Note |
|---|---|---|---|
| pre-init | 0x065415F5 | 0x269 | auto-retrain; ~617 frames since boot |
| post-init +2 s | 0x065415F5 | 0x29A | init re-run: chip ID 0x5647, 93 writes |
| +4 s | 0x065415F7 | 0x2BC | +34 frames / ~2.1 s = ~16 fps |

mbx0 decode: bits[6:0] = 0x75/0x77 (rxclk level toggling; link, pll_lock,
clk_train_done, l0/l1 done, err clear — full training); bits[14:7] = **0x2B = RAW10**;
bits[30:15] = **3240 = 2592 x 10 / 8** — exactly the OV5647 FULL-mode line byte count.
Exact arithmetic: (3240 << 15) | (0x2B << 7) | 0x75 = 106,173,941 = 0x065415F5.

**The decoder parses OV5647 RAW10 packets end-to-end:** correct data type, correct word
count, correct frame rate (15.63 fps design, ~16 measured). The pixel path is confirmed
at the packet level — the last unknown before the DDR capture core.

**Pixel-clock note (matters for the capture build):** PIXEL_CLOCK_I = RX_CLK_G x 2
~ 109.4 MHz actual vs the OV5647 FULL-mode pixel rate of 87.5 Mpx/s (25% high).
Harmless here — DATA_TYPE_O / WORD_COUNT_O / FRAME_END_O are parser-domain outputs
(the frame count proves it) and DATA_PXL0_O stays unused. The capture build
(G_FORMAT:1, stream -> DDR) must first retune PF_CCC_C1 so the parallel/stream side
runs at the true pixel rate (87.5 MHz = RX_CLK_G x 1.6 at the actual 437.5 Mbps/lane);
exact CCC divider plan TBD.

**Next (M2 capture):** stream -> DDR frame writer per build spec §6.1 (TDATA/TVALID/
TLAST/TUSER[0]=SOF, no TREADY), G_FORMAT:0 -> 1, DT reserved-memory carve-out
0x90000000 / 16 MB (meta-tkemp), fabric -> DDR via the existing interconnect path
(FIC_0_PERIPHERALS:AXI4mmaster0 -> MSS_WRAPPER:FIC_0_AXI4_INITIATOR). TB stimulus:
hdl/AXI4_STREAM_DATA_GENERATOR.

## 2026-12-30 — M2b frame writer RTL + simulation handoff (technical session)

### Implemented on Xeon (uncommitted)

- `script_support/hdl/frame_writer.v` and `script_support/hdl/frame_writer_tb.v` are new,
  untracked files on branch `mipi-csi2-rx`; no commit or push was made.
- The core implements eight 8 MiB-default slots, oldest-frame overwrite, 38-bit
  AXI4 write addresses, 64-bit INCR bursts, a 32-bit full-AXI CSR slave, overflow
  invalidation, and status/error registers. `BOUNDARY_MODE` 0 uses explicit
  start/end strobes, 1 is generic TUSER[0]+TLAST framing, and 2 models the
  decoder-like TUSER[0] start plus TUSER[3] falling-edge frame end.
- Verification fixes: slot bounds now use the allocated slot base (the first
  version incorrectly rejected slot 1 and later); the overflow/slot-error
  combinational loop was removed; TUSER is the actual 16-bit port width.

### Verification actually run on Xeon

```sh
cd /home/tckemp/fpga/polarfire-soc-discovery-kit-reference-design
for mode in 0 1 2; do
  iverilog -g2012 -Wall -Pframe_writer_tb.BOUNDARY_MODE=$mode \
    -o /tmp/frame_writer_sim_$mode \
    script_support/hdl/frame_writer.v script_support/hdl/frame_writer_tb.v
  timeout 60 vvp /tmp/frame_writer_sim_$mode
done
yosys -p 'read_verilog -sv script_support/hdl/frame_writer.v;
  hierarchy -check -top frame_writer; proc; opt; check'
```

- Modes 0, 1, and 2 each printed `ALL FRAME_WRITER TESTS PASSED` with
  `FIFO_DEPTH=32`. Mode 0 covers nine frames/oldest overwrite, multi-burst AXI
  writes under backpressure, overflow with WREADY stuck low, and a two-beat CSR
  write/read burst with ID, response, and RLAST checks. Mode 2 deliberately
  leaves TLAST low and ends the frame on the TUSER[3] falling edge.
- Yosys reported `Found and reported 0 problems.` Generic Yosys also warned that
  it replaced `fifo_data`/`fifo_keep` with registers; Libero memory inference,
  resource usage, and timing are not verified.

### Integration blockers / not done

- No `hdl_source.tcl` registration, component wrapper, SmartDesign wiring,
  Libero build, image build, board power operation, or flash was performed in
  this round.
- The existing generated decoder wrapper is G_FORMAT=0. It explicitly passes
  `AXI_TDATA_WIDTH=64`, `AXI_TKEEP_WIDTH=8`, and `AXI_TSTROBE_WIDTH=8`; the
  readable RTL declares `TUSER_O[15:0]`. A G_FORMAT=1 component must still be
  generated and its actual ports/timing inspected.
- The decoder stream is in `PIXEL_CLOCK_I` (the build log reports about 109.4
  MHz actual and says the capture build must retune it toward 87.5 MHz), while
  this writer has one `ACLK`. A CDC or a deliberate pixel-domain/interconnect
  architecture is required. The inspected FIC0/DMA interconnect parameters have
  `NUM_MASTERS:1` and `*_CLOCK_DOMAIN_CROSSING:false`; no spare master was wired.
- Source inspection is not hardware proof of the boundary contract. The bundled
  guide Table 5-4 says TUSER[0]=SOF and TLAST is line-end; the readable core
  connects `EOF_I(w_sof_axi)` and drives `TUSER_O[0]=eof_dly1`, while
  `TUSER_O[3]=frame_valid_dly1`. Mode 2 is therefore a simulation model, not a
  claim that the hardware IP timing has been proven. Do not use TLAST as EOF.
- The earlier build-log carve-out says `0x90000000`, 16 MB. The current
  eight-frame requirement is eight 8 MiB slots = 64 MiB, so the reservation must
  be re-evaluated as `0x90000000-0x93ffffff`, including DT overlap, fabric
  reachability, and CPU cache invalidation/non-cached access. The 16 MB statement
  is stale for this requirement.
- The stream has no TREADY. FIFO depth, DDR stall tolerance, overflow behavior,
  and actual-rate losslessness still require hardware-rate analysis and testing.

### Book-writing handoff

- Book owner: record the standalone RTL/simulation result in the session log and
  the capture-core chapter/cookbook only with the qualifications above. Do not
  publish “stream-to-DDR capture complete,” “TLAST is frame EOF,” or a verified
  hardware ring yet. Suggested glossary terms: AXI4-Stream, TLAST, TUSER,
  clock-domain crossing, ring buffer, and overwrite-oldest.
- Technical lane still owns any RTL/Tcl/DT/driver changes and any build/flash
  approval. This entry is a handoff, not a hardware verification claim.


## 2026-12-30 — M2b integration status (technical session)

### Completed integration steps

- **RTL registration**: `frame_writer.v` added to `script_support/hdl_source.tcl`.
- **Component Tcl**: Created `script_support/components/FRAME_WRITER.tcl` with `create_hdl_core` and AXI4 slave BIF for the CSR interface.
- **FIC0 interconnect**: Modified `script_support/components/FIC0_INITIATOR.tcl` to add:
  - `NUM_SLAVES:5` (was 4), `NUM_MASTERS:2` (was 1)
  - `SLAVE4` at `0x60020000-0x60020fff`, `DATA_WIDTH:32`, for frame_writer CSR
  - `MASTER1` with `DATA_WIDTH:64` for frame_writer AXI4 master (write-only)
- **SmartDesign**: Modified `script_support/components/FIC_0_PERIPHERALS.tcl` to:
  - Instantiate `frame_writer` as `FRAME_WRITER`
  - Connect `ACLK` and `ARESETn`
  - Connect CSR slave to `FIC0_INITIATOR:AXI4mslave4`
- **Recursive source**: Added `source components/FRAME_WRITER.tcl` to `script_support/MPFS_DISCOVERY_KIT_recursive.tcl`.

### Remaining integration work

1. **AXI4 master connection**: The frame_writer's write-only AXI4 master (`M_AW*`, `M_W*`, `M_B*` channels) must connect to `FIC0_INITIATOR:AXI4mmaster1`. The master ports are scalar, not a BIF, so either:
   - Add an AXI4 master BIF definition in `FRAME_WRITER.tcl`, or
   - Connect each scalar port individually in `FIC_0_PERIPHERALS.tcl` (tedious but straightforward).

2. **Stream input with CDC**: The frame_writer's stream input (`TDATA_I[63:0]`, `TKEEP_I[7:0]`, `TLAST_I`, `TUSER_I[15:0]`, `TVALID_I`, `frame_start_i`, `frame_end_i`) runs in the decoder's `PIXEL_CLOCK_I` domain (~109.4 MHz actual, must retune toward 87.5 MHz). The frame_writer's `ACLK` is in the fabric clock domain. A clock-domain crossing (CDC) is required:
   - Option A: Run the entire frame_writer in `PIXEL_CLOCK_I` and use `MASTER1_CLOCK_DOMAIN_CROSSING:true` on the interconnect.
   - Option B: Add an async FIFO or toggle-based CDC between the pixel clock and fabric clock domains.

3. **Decoder G_FORMAT=1**: The decoder must be configured with `G_FORMAT:1` to output AXI4-Stream instead of native parallel data. The current generated wrapper is `G_FORMAT:0`. A fresh component generation with `G_FORMAT:1` is required, and the actual port widths/timing must be inspected before wiring.

4. **Full Libero build**: Once the above connections are complete, run a full Libero synthesis/P&R/FPE build to verify the integration. The build will fail with "Unconnected input pin" errors until all frame_writer ports are connected.

### Verification status

- **Standalone simulation**: All three boundary modes (0, 1, 2) pass with `FIFO_DEPTH=32`. Mode 0 covers ring overwrite, AXI bursts/backpressure, overflow, and CSR burst tests. Mode 2 models decoder-like TUSER[3] falling-edge framing.
- **Yosys**: `proc; opt; check` reports 0 problems. Generic Yosys warns that it replaces FIFO memories with registers; Libero memory inference and timing remain unverified.
- **Libero build**: Failed at SmartDesign rules check due to unconnected frame_writer stream and AXI4 master ports. The CSR slave connection and interconnect configuration are correct.

### Key cautions for the book

- **TLAST is not frame EOF**: The bundled guide Table 5-4 and the readable RTL confirm TLAST is a line/data-valid end indication. The frame_writer's mode 2 uses TUSER[3] falling edge for frame end, which is a simulation model, not hardware-proven IP timing.
- **64 MiB reservation**: The earlier build-log 16 MB carve-out is stale. The current requirement is eight 8 MiB slots = 64 MiB at `0x90000000-0x93ffffff`. DT reservation overlap, fabric reachability, and CPU cache invalidation/non-cached access must be re-evaluated.
- **No TREADY**: The decoder stream has no TREADY, so FIFO sizing, DDR stall tolerance, and actual-rate losslessness require hardware-rate analysis and testing.


---

## 2026-12-30 (late) — M2b frame_writer fabric integration: address-map fix, master reroute, full build + flash run

**Scope:** get the verified standalone frame_writer RTL into the reference
fabric, build it headless on the Xeon, flash the board, and verify CSR access
from Linux. Stream input stays tied off this round (decoder G_FORMAT stays 0;
the parallel-to-stream adapter decision is deferred — see cautions).

### What changed in the Tcl (all on `mipi-csi2-rx`, uncommitted)

1. **FIC0_INITIATOR.tcl — SLAVE4 address fix.** The first attempt added
   `SLAVE4_START_ADDR:0x60020000` params *before* the pre-existing template
   `SLAVE4_START_ADDR:0x20000000` / `SLAVE4_END_ADDR:0x27ffffff` lines. Libero
   core config takes the **last** duplicate, so the CSR landed at
   0x2000_0000-0x27FF_FFFF and DRC flagged it unreachable from the CPU
   initiator window. Worse, 0x60020000 is the **counter slave's** address
   (window 0x6002_0000-0x6002_0470) — an overlap even if it had won.
   Fix: delete the stale duplicate block entirely; slave4 is now a single
   clean `0x60040000-0x60040fff`, `DATA_WIDTH:32`, `TYPE:1`, 32-bit CSR.
   **Lesson: before adding a parameter block to a create_and_configure_core
   list, grep for an existing block with the same prefix — these interconnect
   Tcl files carry full 32-master/32-slave templates even when NUM_MASTERS/
   NUM_SLAVES select fewer; duplicates resolve last-wins.**
2. **DMA_INITIATOR.tcl — frame_writer master gets the DDR path.** The first
   attempt hung `FRAME_WRITER:AXI4MASTER` off `FIC0_INITIATOR:AXI4mmaster1`,
   whose slaves are only the FIC0 peripherals — no DDR reach. The DMA reaches
   DDR through DMA_INITIATOR (master0 -> slave0 = 0x0-0xffffffff ->
   `MSS_WRAPPER:FIC_0_AXI4_TARGET`). Rerouted frame_writer the same way:
   DMA_INITIATOR already ships a complete **64-bit MASTER1 template**
   (matching frame_writer's 64-bit `M_WDATA`), so the only change needed was
   `NUM_MASTERS:1 -> 2`; FIC0_INITIATOR reverted to NUM_MASTERS:1.
   **Same duplicate-param trap nearly hit here: a first edit inserted a fresh
   MASTER1 block producing 140 MASTER1_ lines; reverted and used the existing
   template instead.**
3. **FIC_0_PERIPHERALS.tcl** — frame_writer instantiated, stream inputs tied
   to GND (TDATA/TKEEP/TLAST/TUSER/TVALID/frame_start/frame_end), ACLK/ARESETn
   connected, `AXI4mslave4 <-> AXI4SLAVE`, `DMA_INITIATOR:AXI4mmaster1 <->
   AXI4MASTER`.
4. IMX477_IF_TOP.tcl restored to HEAD (decoder stays G_FORMAT:0; the
   G_FORMAT=1 stream-port experiment from earlier this session is fully
   reverted).

### Build

- One transient failure recurred once and never again: `sd_create_pin_slices`
  on the **stock** `DMA_CONTROLLER:INTERRUPT {[0:0]}` line died with
  `Error: Invalid range parameter` in one fresh-project run; the identical
  line passed in every other run (8+). Not reproducible; treated as flaky.
  If it recurs, bisect against a pristine-HEAD build before touching edits.
- Gated full flow (synth -> pnr -> HSS_UPDATE+EXPORT_FPE, each stage gated on
  `The Execute Script command succeeded`): **synthesis passed** —
  `Core has been created successfully from 'frame_writer' HDL module`,
  frame_writer x7 in the synth log, slave4 DRC now shows
  `0x6004_0000 - 0x6004_0FFF` and the CPU-unreachable warning is gone.
  Remaining benign warnings: SLAVE4_AWID[0-8] vs AWID[0-7] ID-width (same
  pattern as every other slave) and a 0x20_0000_0000-initiator reachability
  note (that initiator never reaches 0x6xxxxxxx; same for the stock slaves).

### Board baseline (pre-flash, v?/M2 fabric still loaded)

- Board up (uptime ~8 h, SSH OK). `devmem2 0x60030000` -> **0xCAFEBABE**
  (signature slave alive). Counter 0x60020000 mmap -> EPERM because the
  tkemp-counter platform driver owns that region (expected; use sysfs there).
- **0x60040000 reads a static 0x15062901** (unchanged across reads; +0x04
  reads 0, +0x38 aliases +0x00). No slave is mapped there in the loaded
  fabric — this is a default/fixed decode response, not a peripheral. Kept as
  the discriminator: after the reflash, 0x60040038 must read **0x00000000**
  (BOUNDARY_MODE, RO, parameter default 0) and CONTROL must write/read back.
  A lingering 0x15062901 would mean the new design did not take.

### Verification plan (post-flash)

1. FPExpress PROGRAM from the thinkpad (recovery copies already versioned in
   `~/fpga/`: basecounter, build3_recovery, m1_v1, m1_v2, v5_1). Save the new
   job as a versioned copy before overwriting `MPFS_DISCOVERY.job`; md5-check
   Xeon -> thinkpad transfer.
2. JTAG programming resets the SoC; sNVM carries the design across the
   reboot. Wait for SSH (DHCP; check `ip neigh` on the thinkpad if .233 misses).
3. Reads (each wrapped in `timeout 5`): 0x60040038 == 0, 0x60040010 (STATUS)
   == 0, 0x60040000 CONTROL write 1 -> readback 1, BASE_LO write/readback,
   counter sysfs still increments.
4. Only then claim "frame_writer works on the board" at the register level.
   Stream capture (decoder -> adapter -> frame_writer -> DDR) remains a
   separate milestone: needs the G_FORMAT decision, sensor init, and the
   64 MiB carve-out at 0x90000000.

### Cautions carried forward

- The earlier "remaining integration work" list above is superseded on two
  points: the master no longer targets FIC0_INITIATOR:AXI4mmaster1 (it is
  DMA_INITIATOR:AXI4mmaster1), and G_FORMAT=1 regeneration is deferred — this
  build keeps the decoder at G_FORMAT:0 with the writer's stream tied off.
- Mode-2 framing (TUSER[3] falling edge) is still a simulation model, not
  hardware-proven; the decoder CSR/interrupt path (proposed 0x60040000 in the
  M2 notes) is now occupied by frame_writer — if the decoder AXI4-Lite is
  ever connected, pick a different window (e.g. 0x60050000).

---

### 2026-12-31 — Capture-path decoder interface resolved (DS50003472 v6.0) + width reconciliation decided: keep RAW10, add a packer

**Authoritative source.** DS50003472, *PolarFire MIPI CSI-2 Receiver Decoder IP* User Guide, core **v6.0** — matches the instantiated `Microchip:SolutionCore:mipicsi2rxdecoderPF:6.0.0`. Interface facts below are from its Table 5-4 (AXI-4 Stream Initiator Ports) + "Video Data Mapping" section. Caution: the older UG0806 (v10.0) documents the *opposite* TUSER[0]/TLAST semantics (TUSER[0]=frame-end, TLAST=frame-end); it must not be cited for v6.0.

**G_FORMAT=1 (AXI-4 Stream) contract for our config (G_NUM_OF_PIXELS:1, RAW10 width 10, 2 lanes):**
- `TDATA_O` = G_NUM_OF_PIXELS × data-width = **10 bits**, one pixel per PIXEL_CLOCK; pixel 0 at the LSB, each pixel MSB-aligned within its max-width slice.
- `TKEEP_O` = ⌈TDATA_O/8⌉ = 2 bits, tied all-ones. `TLAST_O` = last transfer of each **line** (not frame). `TVALID_O` = data-valid.
- `TUSER_O[15:0]`: **[0]=Start of Frame, [3]=Frame valid VC1**, [7]=Embedded Data Valid; rest reserved.
- **No `TREADY_I`** — source-synchronous, expects a continuously-ready sink. Pixel-side runs on `PIXEL_CLOCK_I`.

This matches frame_writer **BOUNDARY_MODE=2** exactly (TUSER[0]=SOF; EOF = falling edge of delayed TUSER[3]; TLAST ignored) and is the reason the path uses a never-back-pressuring elastic FIFO (capture_cdc, `a6313ed`). frame_writer re-confirmed from RTL: `TDATA_I[63:0]` hard-fixed (only BOUNDARY_MODE/FIFO_DEPTH parameterized), `TKEEP_I[7:0]`→`M_WSTRB`, transparent 64-bit writer — so 10-bit decoder beats cannot attach directly.

**Width reconciliation — decision: keep RAW10, add a packer.** The OV5647 RAW10 path is already hardware-verified (M2, `0f904cb`: mbx0 word count 3240 = 2592×10/8 bytes/line, DT 0x2B, ~16 fps); re-pointing the sensor at RAW8 would break a verified config and is only re-verifiable on hardware. MIPI RAW10 packs 4 pixels → 5 bytes: 2592 px/line → 3240 bytes/line, and 3240 ÷ 8 = **405 beats/line exactly** (every 64-bit beat full, TKEEP=8'hFF, no partial beats); full frame = 2592×1944×10/8 = **6,298,560 B = 6.01 MB < the 8 MiB slot** (787,320 beats, integer). Chain: decoder (10-bit) → **capture_packer** (new, iverilog-verifiable) → capture_cdc (CDC) → frame_writer (mode 2). Set-aside alternative: RAW8 + G_NUM_OF_PIXELS:8 → 64-bit byte-aligned beats (pure capture_cdc, no packer, and PIXEL_CLOCK÷8 would also clear the −9.596 ns pixel-clock violation) — rejected as primary only because it sacrifices the verified RAW10 config + 10-bit quality; retained as fallback.

**Next (not done — no capture claim):** capture_packer.v + testbench (iverilog gate) → decoder G_FORMAT:0→1 regeneration → SmartDesign wiring → pixel-clock retune → full build → hardware verify.

---

### 2026-12-31 — capture_packer implemented + iverilog-verified (commit 9968db7)

`script_support/hdl/capture_packer.v` + `capture_packer_tb.v` (commit `9968db7`, branch `mipi-csi2-rx`, pushed) convert the decoder's 10-bit RAW10 AXI-Stream pixel beats to frame_writer's 64-bit beats via the standard MIPI CSI-2 RAW10 pack (4 px → 5 bytes: four `P[9:2]` bytes + one `{P3[1:0],P2[1:0],P1[1:0],P0[1:0]}` byte) through a circular byte FIFO that absorbs the 5-byte-group / 8-byte-beat misalignment (LCM 40 bytes). Output beats little-endian (stream byte k → `TDATA_O[8k +: 8]`), TKEEP tied `8'hFF`, TLAST tied 0.

iverilog gate PASSED: (1) 32-px pattern → 5 beats, reconstructed 40 bytes match the expected MIPI packing byte-for-byte; (2) framing — SOF tags the first beat, frame-valid held on all beats, clean fall after the FIFO drains; (3) a 2592-px line → exactly 405 whole beats (3240 bytes, no partial tail).

**Architecture refinement — the packer goes AFTER capture_cdc, on ACLK.** The chain is now decoder → capture_cdc(`DATA_W=10`) → capture_packer(ACLK) → frame_writer (mode 2), superseding the earlier "packer before cdc" sketch. Reason: frame_writer mode 2 samples `TUSER_I[0]`/`TUSER_I[3]` every clock and needs a clean falling edge for EOF; a per-beat TUSER sideband through the CDC goes stale during frame blanking (no beat carries the edge). The packer regenerates framing natively on ACLK — `TUSER_O[0]` pulses on the first beat, `TUSER_O[3]` is a held level cleared once `PIXELS_PER_FRAME` pixels are counted and the byte FIFO drains (SOF-resynced count). Wiring dependencies: capture_cdc instantiated `DATA_W=10, KEEP_W=2`; pixel clock retuned below ACLK (87.5 < 100 MHz) so the CDC write rate stays under the read rate.

Still NOT integrated / no bitstream / no capture claim. Next: decoder G_FORMAT:0→1 regen → SmartDesign wiring → pixel-clock retune → full build → hardware verify.

---

### 2026-12-31 — capture-path integration TB catches + fixes a multi-frame framing bug (commit 6469738)

`script_support/hdl/capture_path_tb.v` (commit `6469738`, pushed) is an end-to-end integration TB: decoder model (PIXEL_CLOCK) → capture_cdc(`DATA_W=10`) → capture_packer (ACLK), driving two 32-pixel frames with a blanking gap. It proves the exact fabric chain before the SmartDesign rewiring.

It caught a real multi-frame bug the single-frame packer TB could not: `frame_done` stays high until the next SOF clears it, so a drained FIFO re-fired the frame-valid *fall* over frame 2's SOF *rise* → frame 2 never became valid. Fixed in `capture_packer.v` by gating the fall on `frame_valid` (one-shot, one clean falling edge per frame). Added `phase4_multiframe` to `capture_packer_tb.v` for unit-level regression cover.

All TBs green: combined chain (10 beats, per-frame SOF + frame-valid across the CDC, frame-0 bytes match the MIPI packing, `wfull` never asserts) + packer (packing, single-frame framing, 2592-px line → 405 beats, 2-frame framing). The chain to be wired — decoder → capture_cdc(`DATA_W=10`) → capture_packer(ACLK) → frame_writer (mode 2) — is proven in sim, de-risking the rewiring.

Still NOT integrated / no bitstream / no capture claim. Next: decoder G_FORMAT:0→1 regen → SmartDesign wiring → pixel-clock retune → full build → hardware verify.

---

### 2026-12-31 — M3 capture path built, flashed, tested: BOUNDARY_MODE gap, `default_nettype` leak, mode-2 SOF-pulse bug, timing attribution

**Builds.**

| commit | what | result |
|---|---|---|
| `a6cc6e5` | capture chain wired in SmartDesign (decoder → CAP_CDC → CAP_PACKER → FRAME_WRITER), decoder G_FORMAT:1 | build ALL_STAGES_SUCCEEDED 15:37, flashed; hardware test found BOUNDARY_MODE=0 |
| `a64162a` | `frame_writer_m2.v` wrapper bakes `.BOUNDARY_MODE(2)`, `.FIFO_DEPTH(256)`; `FRAME_WRITER_M2.tcl` HDL+ core (same two BIFs); `hdl_source.tcl` import; recursive source; `FIC_0_PERIPHERALS.tcl` instantiates `frame_writer_m2` as `FRAME_WRITER` | SYNTHESIZE failed (default_nettype) |
| `80fd7ad` | restore `` `default_nettype wire`` in `capture_cdc.v`, `capture_cdc_raw10.v`, `frame_writer_m2.v` | ALL_STAGES_SUCCEEDED 20:26, flashed; BOUNDARY_MODE=2; first capture attempt → protocol errors |
| `665aa94` | timing: `script_support/constraints/MPFS_DISCOVERY_KIT_camera_async.sdc` + tcl appends it to the derived SDC after `derive_constraints_sdc` | in the next build |
| `a479e16` | capture_packer SOF one-cycle pulse fix + TB monitor; `frame_writer_m2` local reset re-register (`areset_q`) | build started 20:33 |

**Hardware test of `a6cc6e5`.** Link up: `mbx0 = 0x77` → `cam_link=1`, `stat_sync = 0b111011` (rxclk 1, pll_lock 1, clk_train_err 0, clk_train_done 1, l1_train_done 1, l0_train_done 1); `dtype_sync`/`wc_sync` = 0 (pins parked at GND under G_FORMAT:1); `mbx2` (`rxclk_edges`) counting; `mbx1` 0. **`0x60040038` BOUNDARY_MODE read 0, not 2.** SmartDesign has no HDL-core parameter override (`create_hdl_core` / `sd_instantiate_hdl_core` take no parameter argument; `hdl_core_*` = bif ops + delete/extract parameters only); mode 0 needs `frame_start_i`/`frame_end_i` which are tied GND → no capture. Fix: the `frame_writer_m2` wrapper (same pattern as `capture_cdc_raw10`).

**SYNTHESIZE failure after the wrapper:** `@E: CG306 …/CoreUARTapb_C0/CoreUARTapb_C0_0/rtl/vlog/core/fifo_256x8_g5.v:51:39 …default_nettype is set to none. Net type of GEQTH must be declared` / `:240 … INV_1_Y` → 2 syntax errors. `` `default_nettype none`` persists to the end of the compilation unit and Synplify compiles all files in one pass; our three files set it without restoring. Rule: every file that opens with `` `default_nettype none`` ends with `` `default_nettype wire``.

**First capture attempt on `80fd7ad`:** `0x60040010` STATUS = `0x44` (bit2 fifo_empty, bit6 protocol_error), ERROR_COUNT climbing ~14.3 M/s (= packed beat rate), FRAME_COUNT 0, FIFO_COUNT 0, frame_active never seen over 40 samples. Beats arrive while the writer is idle ⇒ `boundary_sof` (TUSER_I[0]) never fires ⇒ **`capture_packer` held `TUSER_O[0]` high between emitted beats** (`sof_tag_r <= sof_pending` in the emit branch, but not cleared in the non-emit branch) while `frame_writer` mode 2 samples `boundary_sof = TUSER_I[0]` **ungated by TVALID** ⇒ start_event on a non-valid cycle, then `busy_protocol_event = frame_active && boundary_sof` → `frame_invalid` → discard → idle_protocol_event per beat. Fix `a479e16`: clear `sof_tag_r` when `!emit` (one-cycle pulse coincident with `TVALID_O`); `capture_packer_tb.v` gains a protocol monitor ("TUSER_O[0] high with TVALID_O=0" → FAIL); negative control with the old RTL gives 28 errors, fixed RTL passes both TBs (`capture_packer_tb` ALL PHASES PASSED; `capture_path_tb` PASS).

**Timing (corrected attribution — earlier "none in the camera IP" was wrong, that was top-100-only).** Per-domain worst slack (ns):
- `80fd7ad` (r1_s3): FIC_0_CLK 125 MHz −1.013 (`CORERESET_0/dff_15 → ARESETn → TUSER_I gate → FRAME_WRITER/u_fw/fifo_data[122][59]:EN`, ARESETn net 4.793 ns); Y_DIV 56.256 MHz −4.957 (IOD reset-recovery, `ALn` pins, pre-existing); pixel 112.511 MHz −1.607 (worst = pre-existing reset→`DFN1_0:D`, paths 2–5 = `CAP_CDC/u_cdc/rptr_gray[*] → rptr_gray_s1[*]` −1.060…−0.951, ours); hold −4.501 (`COUNTER_AXI_SLAVE/stat_meta[*]`, pre-existing).
- `a6cc6e5` (r1_s4): FIC_0_CLK +0.119 — its worst path was `CAP_CDC/u_cdc/wptr_gray[7] → wptr_gray_s1[7]`; Y_DIV −4.984; pixel −1.851; hold −4.512.
- Root cause of the CDC violations: no `set_clock_groups -asynchronous` in force (the orphan `script_support/constraints/fic_clocks.sdc` is unimported and uses a stale instance name). Fix `665aa94`: `MPFS_DISCOVERY_KIT_camera_async.sdc` = `set_clock_groups -name {camera_async} -asynchronous -group {REF_CLK_50MHz, PF_CCC_C0 OUT0..OUT3} -group {MIPI_RX_CLK_P, OV5647_IF_TOP_0/CAM_IOD_0/PF_IOD_0/PF_CLK_DIV_FIFO/I_CDD/Y_DIV, OV5647_IF_TOP_0/PF_CCC_C1_0/PF_CCC_C1_0/pll_inst_0/OUT0}`, appended to the derived SDC by `MPFS_DISCOVERY_KIT_REFERENCE_DESIGN.tcl`.
- `frame_writer_m2` wrapper now re-registers ARESETn into `areset_q` (async assert, 1-cycle deassert) so the frame_writer reset/enable cone is timed from a local flop.
- Evidence copies: `~/Desktop/camera_project_book/logs/timing-m3-2026-12-31/` (+ `NOTES.md`).

**Hardware frame-buffer plan (next test):** board DT reserve `region@84000000` (64 MiB, nomap non-reusable) → `BASE_LO=0x84000000`, `BASE_HI=0`, `SLOT_SIZE=0x800000` (8 × 8 MiB), `CONTROL=1`.

**Not done:** no capture claim — no frame has been committed to DDR yet; pixel-clock retune (112.511 → 87.5 MHz) not done.

## 2027-01-01 (early) — M3 capture works: frames in DDR, timing closes (technical session)

**Build:** run 4 = `a6a6771` + `c69de76` on top of `a479e16` (run 3) → `ALL_STAGES_SUCCEEDED`
2027-01-01 03:08:32; job 5,820,053 B; flashed 03:12 as `m3d` (FPExpress `PROGRAM PASSED`,
`Chain programming PASSED`).

**Timing, with the async clock-group SDC finally in force** (`timing_summary_r1_s1_c69de76.rpt`):

| clock domain | `80fd7ad` (no SDC) | `c69de76` (SDC) |
|---|---|---|
| FIC_0_CLK OUT0 — 125.000 MHz | −1.013 | **+0.759** (`slow_lv_lt`) |
| FIC_0_CLK OUT3 — 50.000 MHz | +2.696 | +2.586 |
| `PF_CLK_DIV_FIFO/I_CDD/Y_DIV` — 56.256 MHz | −4.957 | +3.803 |
| `PF_CCC_C1 ... OUT0` — 112.511 MHz (pixel) | −1.607 | +4.377 |

Worst setup path: `FRAME_WRITER/u_fw/slot_size[5]:CLK → FRAME_WRITER/u_fw/current_write_addr[35]:D`,
Delay 7.036, Arrival 14.437, Required 15.196, corner `slow_lv_lt`, slack +0.759. The multi-pass
stopped after seed 1 ("Have met stopping criterion (all timing constraints have been met)").
Hold: the cross-domain `stat_meta[*]` set is gone; the top-100 min list is now 99/100
decoder-internal `mipicsi2rxdecoderPF_C0_0/MSC_i_64/MSC_i_67/MSC_i_*` paths at −3.292
(pre-existing vendor IP — 95/100 of `80fd7ad`'s hold list too). P&R's min-delay repair loop
reported −3.292 → −2.098 → −0.708 → −0.579 → −0.265 over 5 iterations, but the saved SmartTime
report still shows −3.292 and the tool still prints `Warning: Timing constraints have not been
met.` → **setup met; hold not verifiably closed (vendor decoder internal)**.

**Capture on the board** (frame_writer base `0x60040000`): BASE_LO `0x84000000`, BASE_HI 0,
SLOT_SIZE `0x00800000`, CONTROL 1. `0x60040038` BOUNDARY_MODE = 2; `mbx0 = 0x77` (link up).
FRAME_COUNT climbs ~15/s (45 after 3 s; 1329 / 1450 in later polls); LAST_FRAME_BYTES =
`0x00601BC0` = 6,298,560 exactly; VALID_COUNT 7 of 8; OVERWRITE_COUNT cycles. DDR decode of the
oldest valid slot (slot 6, 0x87000000) after stopping the writer: **5,038,848 pixels =
2592 × 1944**, min 0 / max 32 / mean 15.29 / σ 1.33 (dark frame). Writer re-enabled afterwards
(685 → 710).

**Three faults fixed after the BOUNDARY_MODE wrapper** (each proved on silicon before the next
build):

1. `capture_packer.v` held `TUSER_O[0]` high between emitted beats — `sof_tag_r <= sof_pending`
   only inside the emit branch, never cleared. Mode 2 samples `boundary_sof = TUSER_I[0]` every
   clock (not TVALID-gated) → start then `busy_protocol_event` → `frame_invalid` → every frame
   discarded → STATUS `0x44`. Fix (`a479e16`): `sof_tag_r <= 1'b0` in the else branch; TB gained
   a protocol monitor (old RTL: 28 errors).
2. `capture_cdc_raw10.v`: the decoder pulses `TUSER_O[0]` (SOF) **only while TVALID_O is low**
   (blanking), and the CDC wrote `wuser` only when `wr_en` (=TVALID_O) → the SOF never reached
   the packer (this is why run 3, `m3c`, still gave STATUS `0x44`, FRAME_COUNT 0). Proven with
   new `capture_obs.v` counters re-purposing the GND-parked OBS ports → `mbx0`:
   `sof_any_cnt` (word_count field) = 511 → 560 in ~3 s ≈ 16/s = frame rate; `sof_val_cnt`
   (data_type field) = 0. Fix (`c69de76`): rising-edge detect + `sof_pend_w`, `wuser_eff = {wuser[3:1], sof_rise|sof_pend_w}`;
   new `sof_gap_tb.v`.
3. The `set_clock_groups` appended to `MPFS_DISCOVERY_KIT_derived_constraints.sdc` was
   overwritten: `derive_constraints_sdc` runs again when SYNTHESIZE starts
   (`Warning: The derived constraint files already exist. Click 'Ok' to continue and overwrite
   these files`). Fix (`a6a6771`): `import_files -sdc` + `organize_tool_files` for SYNTHESIZE,
   PLACEROUTE and VERIFYTIMING, each with its **full** file list (the call replaces the tool's
   list).

Also in `a479e16`: `frame_writer_m2.v` re-registers `ARESETn` into `areset_q` (async assert,
1-cycle deassert) so the FIFO write-enable cone no longer starts from the 4.79 ns global reset net.

**Open:** ERROR_COUNT still increments ~1.7 M/s and the sticky STATUS bits overflow (bit4),
protocol_error (bit6), frame_error (bit9) are set — likely `idle_protocol_event` (beats arriving
while the writer is idle between frames; the stream delivers more beats than the packer's
5,038,848-pixel count consumes). All frames still commit. Hold −3.292 residual. Pixel clock
still 112.511 MHz (87.5 target).

**Evidence:** `~/Desktop/camera_project_book/logs/timing-m3-2026-12-31/` (`*_c69de76.*`,
`camera_async.sdc`, `NOTES.md` §8, `README.md`).
