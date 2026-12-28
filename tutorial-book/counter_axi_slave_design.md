# Counter AXI Slave — Verilog Design Summary

**File:** `script_support/hdl/counter_axi_slave.v` (261 lines at commit `fe9054e`)  
**Target:** PolarFire SoC FIC0, slave2 @ `0x60020000`  
**Clock:** 125 MHz (`FIC_0_CLK` from `PF_CCC_C0.tcl`)  
**Protocol:** Full AXI4 slave with INCR burst support

## Register Map

| Offset | Name | Access | Description |
|--------|------|--------|-------------|
| 0x00 | COUNTER | RO | Reads `BASE + counter`; counter increments at 1 Hz; writes return OKAY but are ignored |
| 0x04 | BASE | RW | Byte-strobed replacement value |
| 0x08 | IRQ_STATUS | RO + W1C | Bit 0 is the level-held interrupt pending bit; write 1 to clear |
| 0x0C | HEARTBEAT | RO | Free-running at the bus clock |

## AXI Behavior

- `ARREADY = !rd_busy`, `AWREADY = !wr_busy`, `WREADY = wr_busy` — the READY signals are busy-gated, not tied high.
- Accepts any `ARLEN`/`AWLEN`; emits/consumes `LEN+1` beats, with `RLAST`/`BVALID` on the final beat.
- Read decode: an unmapped single-beat read returns `SLVERR`; an unmapped burst filler beat returns `OKAY` with `RDATA=0`.
- Write response: `BRESP` is `OKAY` when the burst's starting address is mapped, otherwise `SLVERR`. Only `BASE` is writable with `WSTRB`; `COUNTER` and `HEARTBEAT` writes are ignored, and `IRQ_STATUS` uses write-1-to-clear.
- `ARID`/`AWID` are echoed into `RID`/`BID`.

## Interrupt

- The pending bit is set by the 1 Hz tick and cleared by a write-1-to-clear write to `0x08`; a simultaneous increment wins over clear.
- Wired `COUNTER_AXI_SLAVE:IRQ` → `COUNTER_IRQ` → `MSS_INT_F2M[1]` → PLIC IRQ 119.
- The platform driver uses `platform_get_irq()` + `request_irq()`; the handler W1C-acks `0x08` and calls `wake_up_interruptible()`. `poll()` uses `poll_wait()` and returns `EPOLLIN|EPOLLRDNORM` while pending; `free_irq()` is in remove/error paths.

## Integration

- Aperture: `0x470` (`0x60020000–0x60020470`); the register footprint is about `0x10` bytes.
- Device-tree node `tkemp-counter@60020000` under `fabric-bus@40000000`, `compatible = "tkemp,counter"`, 4-cell `reg = <0x0 0x60020000 0x0 0x470>`, plus `interrupt-parent = <&plic>` and `interrupts = <119>`.
- SmartDesign: the HDL core is instantiated in `FIC_0_PERIPHERALS.tcl`; its AXI4SLAVE BIF connects to `FIC0_INITIATOR` slave2. The scalar `COUNTER_IRQ` output connects to `MSS_WRAPPER_0:MSS_INT_F2M[1:1]`, and the former GND tie is removed.
- Build and simulation tools run on the Xeon; FlashPro5 programming runs on the thinkpad.

## Verification

- `counter_axi_slave_tb.v`: 8 single-beat tests, 15 checks, all pass.
- `counter_axi_slave_burst_tb.v`: 4 burst tests, all pass.
- Libero build: `BUILD_EXIT=0`; bitbake driver/overlay build succeeded.
- The board **has been flashed** with the IRQ design; IRQ delivery (PLIC IRQ 119) and the W1C clear are verified on hardware (`/proc/interrupts` counts `SiFive PLIC 119 Edge tkemp-counter` at ~1 Hz; the userspace `poll()` loop `/usr/bin/counter-poll-loop` wakes once per second). `epoll` shares the driver `.poll` path but was not tested separately.
