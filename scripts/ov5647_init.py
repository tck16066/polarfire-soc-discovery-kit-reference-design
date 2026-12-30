#!/usr/bin/env python3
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
OE_ENABLE = [
    (0x3000, 0x0f),
    (0x3001, 0xff),
    (0x3002, 0xe4),
]

STREAM_STOP_LP11 = [(0x4800, 0x25), (0x4202, 0x0f), (0x300d, 0x01)]

COMMON_REGS = [
    (0x0100, 0x00),
    (0x0103, 0x01),
    (0x3034, 0x1a),
    (0x3035, 0x21),
    (0x303c, 0x11),
    (0x3106, 0xf5),
    (0x3827, 0xec),
    (0x370c, 0x03),
    (0x5000, 0x06),
    (0x5003, 0x08),
    (0x5a00, 0x08),
    (0x3000, 0x00),
    (0x3001, 0x00),
    (0x3002, 0x00),
    (0x3016, 0x08),
    (0x3017, 0xe0),
    (0x3018, 0x44),
    (0x301c, 0xf8),
    (0x301d, 0xf0),
    (0x3a18, 0x00),
    (0x3a19, 0xf8),
    (0x3c01, 0x80),
    (0x3b07, 0x0c),
    (0x3630, 0x2e),
    (0x3632, 0xe2),
    (0x3633, 0x23),
    (0x3634, 0x44),
    (0x3636, 0x06),
    (0x3620, 0x64),
    (0x3621, 0xe0),
    (0x3600, 0x37),
    (0x3704, 0xa0),
    (0x3703, 0x5a),
    (0x3715, 0x78),
    (0x3717, 0x01),
    (0x3731, 0x02),
    (0x370b, 0x60),
    (0x3705, 0x1a),
    (0x3f05, 0x02),
    (0x3f06, 0x10),
    (0x3f01, 0x0a),
    (0x3a08, 0x01),
    (0x3a0f, 0x58),
    (0x3a10, 0x50),
    (0x3a1b, 0x58),
    (0x3a1e, 0x50),
    (0x3a11, 0x60),
    (0x3a1f, 0x28),
    (0x4001, 0x02),
    (0x4000, 0x09),
    (0x3503, 0x03),
]

MODE_2592X1944 = [
    (0x3036, 0x69),
    (0x3821, 0x02),
    (0x3820, 0x00),
    (0x3612, 0x5b),
    (0x3618, 0x04),
    (0x5002, 0x41),
    (0x3814, 0x11),
    (0x3815, 0x11),
    (0x3708, 0x64),
    (0x3709, 0x12),
    (0x3800, 0x00),
    (0x3801, 0x00),
    (0x3802, 0x00),
    (0x3803, 0x00),
    (0x3804, 0x0a),
    (0x3805, 0x3f),
    (0x3806, 0x07),
    (0x3807, 0xa3),
    (0x3808, 0x0a),
    (0x3809, 0x20),
    (0x380a, 0x07),
    (0x380b, 0x98),
    (0x3811, 0x10),
    (0x3813, 0x06),
    (0x3a09, 0x28),
    (0x3a0a, 0x00),
    (0x3a0b, 0xf6),
    (0x3a0d, 0x08),
    (0x3a0e, 0x06),
    (0x4004, 0x04),
    (0x4837, 0x19),
    (0x4800, 0x24),
    (0x0100, 0x01),
]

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
