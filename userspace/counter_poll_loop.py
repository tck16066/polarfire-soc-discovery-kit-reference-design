#!/usr/bin/env python3
"""counter_poll_loop.py — userspace poll() demo for the /dev/tkemp-counter IRQ.

Waits on the counter device for its fabric interrupt (a new count), prints the
counter, and repeats until you press Ctrl-C. This is the userspace half of the
interrupt path: the driver's IRQ handler raises the device wait queue, poll()
(select.poll -> poll(2)) wakes, and we sample the counter. epoll_wait() rides
this same driver .poll path.

The counter is read with ioctl TKEMP_IOC_GET_COUNTER, not read(). read() is
consume-once per open() (a second read on the same fd returns 0 / EOF by
design), so it is not usable in a loop; the ioctl is the driver's documented
polling path and also clears the pending-event flag that poll() waits on.

Run on the board (needs the tkemp-counter driver loaded):

    python3 counter_poll_loop.py
"""
import fcntl
import os
import select
import struct
import sys
import time

DEV = "/dev/tkemp-counter"
TIMEOUT_MS = 5000  # counter ticks ~1 Hz, so 5 s is a generous wake timeout

# _IOR('k', 1, u32) == TKEMP_IOC_GET_COUNTER (0x80046b01), built the same way
# the kernel's _IOC macro does: (dir << 30) | (size << 16) | (type << 8) | nr.
_IOC_READ = 2
TKEMP_IOC_GET_COUNTER = (_IOC_READ << 30) | (4 << 16) | (ord('k') << 8) | 1


def get_counter(fd):
    """Read the counter as a u32 via ioctl; also clears the pending-event flag."""
    buf = bytearray(4)
    fcntl.ioctl(fd, TKEMP_IOC_GET_COUNTER, buf)
    return struct.unpack("=I", bytes(buf))[0]


def main():
    try:
        fd = os.open(DEV, os.O_RDONLY)
    except FileNotFoundError:
        sys.exit("error: %s not found - is the tkemp-counter driver loaded?" % DEV)

    # Consume any event already pending so the first POLLIN below is a fresh
    # IRQ wake-up rather than a stale flag left by a previous reader.
    try:
        get_counter(fd)
    except OSError:
        pass

    poller = select.poll()
    poller.register(fd, select.POLLIN)

    reads = 0
    try:
        while True:
            if not poller.poll(TIMEOUT_MS):
                print("no POLLIN within %d ms - is the IRQ firing?" % TIMEOUT_MS,
                      file=sys.stderr)
                continue
            value = get_counter(fd)
            reads += 1
            print("[%4d] %s  counter=%d"
                  % (reads, time.strftime("%H:%M:%S"), value), flush=True)
    except KeyboardInterrupt:
        print("\nstopped after %d read(s)" % reads, file=sys.stderr)
    finally:
        os.close(fd)


if __name__ == "__main__":
    main()