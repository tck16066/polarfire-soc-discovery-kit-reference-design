#!/usr/bin/env python3
"""
gen_ov5647_init.py — build ov5647_init.py from the mainline Linux driver.

Why a generator and not a hand-written table:
  The OV5647 FULL-mode config is ~85 SCCB registers (common + mode + MIPI
  control). Transcribing those by hand invites a single-digit typo that would
  silently mis-clock the PLL. Parsing drivers/media/i2c/ov5647.c verbatim and
  emitting the Python table keeps the derivation auditable and repeatable —
  which matters because this script is also the book's evidence that the init
  was sourced from mainline, not guessed.

Stream-start ordering mirrors the driver's power_on -> enable_streams path:
    sensor_oe_enable_regs
    -> ov5647_stream_stop        (coax lanes into LP-11 first)
    -> ov5647_common_regs
    -> ov5647_2592x1944_10bpp    (mode regs; trailing {0x0100,0x01} wakes it)
    -> virtual channel 0         (MIPI_CTRL14 bits[7:6] cleared, RMW)
    -> standby check             (read 0x0100; if bit0==0 write 0x01)
    -> MIPI_CTRL00 = 0x04        (clock lane enabled + ungated => continuous HS clock)
    -> FRAME_OFF  = 0x00
    -> PAD_OUT    = 0x00

Register/bit facts verified against ov5647.c (torvalds/linux master):
    MIPI_CTRL00_CLOCK_LANE_DISABLE  BIT(0)   -> 0x4800 bit0
    MIPI_CTRL00_BUS_IDLE            BIT(2)   -> 0x4800 bit2
    MIPI_CTRL00_LINE_SYNC_ENABLE    BIT(4)
    MIPI_CTRL00_CLOCK_LANE_GATE     BIT(5)
    OV5647_REG_MIPI_CTRL00          0x4800
    OV5647_REG_MIPI_CTRL14          0x4814  (channel mask GENMASK(7,6), shift 6)
    OV5647_REG_FRAME_OFF_NUMBER     0x4202
    OV5640_REG_PAD_OUT              0x300d
    OV5647_SW_STANDBY               0x0100  (bit0: 1=active per driver check)
    OV5647_REG_CHIPID               0x300a  (16-bit, reads 0x5647)

Template strategy: the emitted script is a PLAIN string here (not an f-string),
so its own f-strings and dict/braces pass through untouched; only the three
register lists are injected via .replace() on @@...@@ tokens.
"""
import re

SRC = "/Users/trevorkemp/.hermes/cache/scratch/mipi_edit/ov5647.c"
OUT = "/Users/trevorkemp/.hermes/cache/scratch/mipi_edit/ov5647_init.py"


def extract_array(text, name):
    """Return [(reg, val), ...] from a 'static const struct reg_sequence NAME[] = {...};' block."""
    m = re.search(r"struct reg_sequence\s+" + re.escape(name) + r"\[\]\s*=\s*\{(.*?)\n\};",
                  text, re.S)
    if not m:
        raise SystemExit(f"FATAL: array {name} not found in {SRC}")
    pairs = re.findall(r"\{\s*(0x[0-9a-fA-F]+)\s*,\s*(0x[0-9a-fA-F]+)\s*\}", m.group(1))
    if not pairs:
        raise SystemExit(f"FATAL: no pairs parsed from {name}")
    return [(int(r, 16), int(v, 16)) for r, v in pairs]


def py_list(pairs):
    body = ",\n    ".join(f"(0x{r:04x}, 0x{v:02x})" for r, v in pairs)
    return "[\n    " + body + ",\n]"


TEMPLATE = r'''#!/usr/bin/env python3
"""
ov5647_init.py — configure an OV5647 (RPi Camera V1.3) on the PolarFire bench
for MIPI CSI-2 streaming, to test the J11 clock lane.

Context
-------
The bench module was an IMX378-form-factor part whose MIPI clock lane never
toggled (M1 verdict: clock lane dead). The user swapped in a Raspberry Pi
Camera V1.3 (OmniVision OV5647) over the same physically-damaged ribbon. The
OV5647 is a different sensor: SCCB address 0x36 (not the IMX 0x1A), 16-bit
register addresses, 8-bit data, and a completely different init. The IMX init
script cannot configure it, and an unconfigured sensor emits no MIPI clock —
so this script exists to get the OV5647 emitting before we read the mailboxes.

Mode choice: 2592x1944 "FULL" (FREQ_INDEX_FULL). The driver's link frequency
for FULL is 218.75 MHz; in MIPI D-PHY the per-lane bit rate = 2 x link_freq,
and equivalently pixel_rate(87.5 Mpx/s) x 10 bpp / 2 lanes = 437.5 Mbps/lane.
That is within ~3% of the v5.1 fabric's IOD RX tuning (450 Mbps/lane), the
closest the OV5647 offers — so a live mbx2 (rxclk edge counter) will mean the
clock lane physically conducts, not merely that we mis-set a rate.

Wire format (same SCCB framing as the IMX, different address):
    write  i2ctransfer -y 1 w3@0x36 <reg_hi> <reg_lo> <val>
    read   i2ctransfer -y 1 w2@0x36 <reg_hi> <reg_lo> r1

Source of every register: torvalds/linux drivers/media/i2c/ov5647.c, extracted
verbatim by gen_ov5647_init.py (see that script for the parse + ordering).
"""
import subprocess
import sys

I2C_BUS = "1"          # fabric CoreI2C -> /dev/i2c-1 -> J11 SCCB
ADDR = 0x36            # OV5647 7-bit SCCB address
CHIP_ID = 0x5647       # expected 16-bit chip ID at 0x300a

# --- register tables (verbatim from ov5647.c) ---
OE_ENABLE = @@OE_LIST@@

STREAM_STOP_LP11 = [(0x4800, 0x25), (0x4202, 0x0f), (0x300d, 0x01)]

COMMON_REGS = @@COMMON_LIST@@

MODE_2592X1944 = @@MODE_LIST@@

# --- stream-on constants (decoded from ov5647.c defines) ---
REG_MIPI_CTRL00 = 0x4800
REG_MIPI_CTRL14 = 0x4814
REG_FRAME_OFF = 0x4202
REG_PAD_OUT = 0x300d
REG_STANDBY = 0x0100
MIPI_CTRL00_STREAM = 0x04   # BUS_IDLE bit only: clock lane enabled(bit0=0)+ungated(bit5=0)
VC_MASK = 0xC0              # MIPI_CTRL14 bits[7:6] = virtual channel


def sccb_write(reg, val):
    cmd = ["i2ctransfer", "-y", I2C_BUS, f"w3@{ADDR:#x}",
           f"{(reg >> 8) & 0xff:#x}", f"{reg & 0xff:#x}", f"{val & 0xff:#x}"]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        raise RuntimeError(f"write {reg:#06x}={val:#04x} FAILED: {r.stderr.strip()}")
    return r


def sccb_read(reg):
    cmd = ["i2ctransfer", "-y", I2C_BUS, f"w2@{ADDR:#x}",
           f"{(reg >> 8) & 0xff:#x}", f"{reg & 0xff:#x}", "r1"]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        raise RuntimeError(f"read {reg:#06x} FAILED: {r.stderr.strip()}")
    tok = r.stdout.strip().split()[-1]
    return int(tok, 16)


def main():
    dry = "--dry-run" in sys.argv
    force = "--force" in sys.argv

    if dry:
        print("DRY RUN - no SCCB traffic. Intended sequence:")
        n = 0
        for reg, val in OE_ENABLE:
            print(f"  W {reg:#06x} = {val:#04x}   (oe_enable)"); n += 1
        for reg, val in STREAM_STOP_LP11:
            print(f"  W {reg:#06x} = {val:#04x}   (stream_stop LP-11)"); n += 1
        for reg, val in COMMON_REGS:
            print(f"  W {reg:#06x} = {val:#04x}"); n += 1
        for reg, val in MODE_2592X1944:
            print(f"  W {reg:#06x} = {val:#04x}"); n += 1
        print(f"  RMW {REG_MIPI_CTRL14:#06x} <- old & ~{VC_MASK:#04x}  (virtual channel 0)")
        print(f"  R {REG_STANDBY:#06x}; if bit0==0 -> W 0x01   (standby check)")
        print(f"  W {REG_MIPI_CTRL00:#06x} = {MIPI_CTRL00_STREAM:#04x}   (continuous HS clock)")
        print(f"  W {REG_FRAME_OFF:#06x} = 0x00")
        print(f"  W {REG_PAD_OUT:#06x} = 0x00")
        print(f"total plain writes: {n} (+ VC/standby RMW ops)")
        return

    # --- chip-ID sanity gate ---
    hi = sccb_read(0x300a)
    lo = sccb_read(0x300b)
    got = (hi << 8) | lo
    print(f"chip ID @0x300a/b = {hi:#04x} {lo:#04x} -> {got:#06x} (expect {CHIP_ID:#06x})")
    if got != CHIP_ID and not force:
        print("ABORT: chip ID mismatch (use --force to override)")
        sys.exit(2)

    n = 0
    for reg, val in OE_ENABLE:
        sccb_write(reg, val); n += 1
    for reg, val in STREAM_STOP_LP11:
        sccb_write(reg, val); n += 1
    for reg, val in COMMON_REGS:
        sccb_write(reg, val); n += 1
    for reg, val in MODE_2592X1944:
        sccb_write(reg, val); n += 1

    # virtual channel 0: read-modify-write MIPI_CTRL14, clear bits[7:6]
    old = sccb_read(REG_MIPI_CTRL14)
    sccb_write(REG_MIPI_CTRL14, old & ~VC_MASK & 0xFF)
    print(f"VC: 0x{old:02x} -> 0x{old & ~VC_MASK & 0xFF:02x} (MIPI_CTRL14)")

    # standby check (mirror driver set_mode): if bit0 clear, set it
    sb = sccb_read(REG_STANDBY)
    if not (sb & 0x01):
        sccb_write(REG_STANDBY, 0x01)
        print(f"standby: was {sb:#04x}, wrote 0x01")
    else:
        print(f"standby: already awake ({sb:#04x})")

    sccb_write(REG_MIPI_CTRL00, MIPI_CTRL00_STREAM)
    sccb_write(REG_FRAME_OFF, 0x00)
    sccb_write(REG_PAD_OUT, 0x00)
    n += 3

    print(f"DONE: {n} plain writes + VC/standby ops. OV5647 should now be streaming.")


if __name__ == "__main__":
    main()
'''


def main():
    with open(SRC) as f:
        text = f.read()

    oe = extract_array(text, "sensor_oe_enable_regs")
    common = extract_array(text, "ov5647_common_regs")
    mode = extract_array(text, "ov5647_2592x1944_10bpp")

    # Sanity: confirm we pulled the right tables (sizes + a known anchor each).
    assert (0x3000, 0x0f) in oe, "oe_enable anchor missing"
    assert (0x0100, 0x00) in common and (0x3503, 0x03) in common, "common anchor missing"
    assert (0x3036, 0x69) in mode and (0x0100, 0x01) in mode, "mode anchor missing"

    print(f"oe_enable : {len(oe)} regs")
    print(f"common    : {len(common)} regs")
    print(f"mode 5MP  : {len(mode)} regs")

    script = (TEMPLATE
              .replace("@@OE_LIST@@", py_list(oe))
              .replace("@@COMMON_LIST@@", py_list(common))
              .replace("@@MODE_LIST@@", py_list(mode)))

    with open(OUT, "w") as f:
        f.write(script)
    print(f"\nwrote {OUT}")


if __name__ == "__main__":
    main()