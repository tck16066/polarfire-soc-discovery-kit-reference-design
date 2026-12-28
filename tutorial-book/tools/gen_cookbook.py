#!/usr/bin/env python3
"""Regenerate tutorial-book/ch15-cookbook.html from the committed design files.

The cookbook explains every line against exact line numbers, so it must be
generated from the files, never hand-copied: line numbers shift the moment
anything is inserted, and a hand-edited page silently lies.

Usage (from anywhere):
    python3 tutorial-book/tools/gen_cookbook.py
    python3 tutorial-book/tools/gen_cookbook.py --sha <code-commit> \
        --out ~/Desktop/fpga_book/ch15-cookbook.html

--sha  commit containing the code described (default below). Update it when the
       design changes. Do NOT pin the book-sync commit: it does not change code
       line numbers and only invites confusion about which tree is described.
--out  output path; defaults to tutorial-book/ch15-cookbook.html in this repo.
       Use the Mac path to sync the local copy.

The explanations live in the note dicts below. When the RTL/Tcl changes, update
the affected notes in the same commit and add a change-log row on the page.
"""
import argparse, html, re
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
DEFAULT_SHA = 'fe9054e'

FILES = {
    'counter_axi_slave.v': 'script_support/hdl/counter_axi_slave.v',
    'debug_slave.v': 'script_support/hdl/debug_slave.v',
    'COUNTER_AXI_SLAVE.tcl': 'script_support/components/COUNTER_AXI_SLAVE.tcl',
    'DEBUG_SLAVE.tcl': 'script_support/components/DEBUG_SLAVE.tcl',
    'hdl_source.tcl': 'script_support/hdl_source.tcl',
    'MPFS_DISCOVERY_KIT_recursive.tcl': 'script_support/MPFS_DISCOVERY_KIT_recursive.tcl',
    'FIC_0_PERIPHERALS.tcl': 'script_support/components/FIC_0_PERIPHERALS.tcl',
    'FIC0_INITIATOR.tcl': 'script_support/components/FIC0_INITIATOR.tcl',
    'build_fpga.sh': 'scripts/build_fpga.sh',
    'flash_board.sh': 'scripts/flash_board.sh',
}

ap = argparse.ArgumentParser()
ap.add_argument('--sha', default=DEFAULT_SHA)
ap.add_argument('--out', default=str(REPO / 'tutorial-book' / 'ch15-cookbook.html'))
args = ap.parse_args()
SHA = args.sha
OUT = args.out
BASE = 'https://github.com/tck16066/polarfire-soc-discovery-kit-reference-design'
BR = 'counter-peripheral'

def read(name):
    with open(REPO / FILES[name], encoding='utf-8') as f:
        return f.read().splitlines()

SIG = {
 'ACLK':'Bus clock (FIC_0_CLK, 125 MHz). Every register updates on its rising edge.',
 'ARESETn':'Active-low reset. Async assert, cleared to a known state; everything with state resets here.',
 'IRQ':'Level interrupt output (active-high). Asserted while a 1 Hz increment is pending; a write-1-to-clear to 0x08 clears it. Wired to MSS_INT_F2M[1] -> PLIC 119.',
 'AWID':'Write-address transaction ID. Latched, echoed on BID so the interconnect can route the response.',
 'AWADDR':'Write byte address. Only [7:0] are decoded — the port itself is already address-decoded by the crossbar.',
 'AWLEN':'Burst length minus one: AWLEN+1 data beats will follow.',
 'AWSIZE':'Bytes per beat as a power of two (2 = 4 bytes).',
 'AWBURST':'Burst type. 01 = INCR: address advances by 4 each beat.',
 'AWLOCK':'Exclusive-access lock. Ignored — accepted only so the interface matches the BIF 1:1.',
 'AWCACHE':'Cacheability hints. Ignored: a register file has no cache behaviour.',
 'AWPROT':'Protection bits. Ignored: no privilege enforcement in this peripheral.',
 'AWQOS':'Quality-of-service hint. Ignored.',
 'AWREGION':'Region identifier. Ignored.',
 'AWVALID':'Master: "the write address above is valid".',
 'AWREADY':'Slave: "I can take an address now". Driven by !wr_busy.',
 'AWUSER':'User sideband. Ignored.',
 'WDATA':'Write data for the current beat.',
 'WSTRB':'Byte strobes: one bit per byte lane; only strobed bytes are written.',
 'WLAST':'Marks the final data beat of the burst.',
 'WVALID':'Master: "WDATA/WSTRB are valid this cycle".',
 'WREADY':'Slave: "I will consume this beat". Tied to wr_busy — see the write path.',
 'WUSER':'User sideband. Ignored.',
 'BID':'Write-response ID: the AWID of the write being acknowledged.',
 'BRESP':'Write response: 00 OKAY, 10 SLVERR.',
 'BVALID':'Slave: "the write response is valid".',
 'BREADY':'Master: "I can accept the response".',
 'BUSER':'User sideband. Tied to 0.',
 'ARID':'Read-address ID. Captured at the address handshake and echoed on every R beat.',
 'ARADDR':'Read byte address of the first beat.',
 'ARLEN':'Burst length minus one: ARLEN+1 beats will be returned.',
 'ARSIZE':'Bytes per beat (2 = 4 bytes).',
 'ARBURST':'Burst type. 01 = INCR: each beat\'s address is the previous + 4.',
 'ARLOCK':'Exclusive-access lock. Ignored.',
 'ARCACHE':'Cacheability hints. Ignored.',
 'ARPROT':'Protection bits. Ignored.',
 'ARQOS':'QoS hint. Ignored.',
 'ARREGION':'Region identifier. Ignored.',
 'ARVALID':'Master: "the read address above is valid".',
 'ARREADY':'Slave: "I can take an address now". Driven by !rd_busy.',
 'ARUSER':'User sideband. Ignored (RUSER is tied to 0).',
 'RID':'Read-response ID: echo of ARID, on every beat.',
 'RDATA':'Read data for this beat.',
 'RRESP':'Read response: 00 OKAY or 10 SLVERR.',
 'RLAST':'Asserted on the final beat of the burst.',
 'RVALID':'Slave: "this beat is valid".',
 'RREADY':'Master: "I accepted this beat".',
 'RUSER':'User sideband. Tied to 0.',
}

def esc(t):
    return html.escape(t, quote=False)

def gh(path, a=None, b=None):
    u = f'{BASE}/blob/{SHA}/{path}'
    if a is not None:
        u += f'#L{a}' + (f'-L{b}' if b and b != a else '')
    return u

# ---------- note resolvers ----------
def resolve(notes, i):
    if i in notes: return notes[i]
    for (a, b, t) in notes.get('_ranges', []):
        if a <= i <= b: return t
    return ''

def table(path, first, last, notes, comment=('//','#'), extra_class=''):
    lines = read(path)
    rows = []
    i = first
    while i <= last:
        ln = lines[i-1] if i-1 < len(lines) else ''
        st = ln.strip()
        if not st:
            i += 1; continue
        if st.startswith(comment):
            j = i
            while j+1 <= last:
                nxt = lines[j].strip() if j < len(lines) else ''
                if nxt.startswith(comment):
                    j += 1
                else:
                    break
            block = '\n'.join(lines[k-1].rstrip('\n') for k in range(i, j+1))
            rows.append((f'{i}–{j}' if j > i else str(i), block, resolve(notes, i)))
            i = j+1
        else:
            rows.append((str(i), ln.rstrip('\n'), resolve(notes, i)))
            i += 1
    out = [f'<table class="lines {extra_class}"><tr><th>Line</th><th>Code</th><th>What it does / why it is here</th></tr>']
    for n, c, t in rows:
        out.append(f'<tr><td class="n">{n}</td><td class="c"><pre>{esc(c)}</pre></td><td class="note">{t}</td></tr>')
    out.append('</table>')
    return '\n'.join(out)

def port_table(path, first, last, intro=''):
    lines = read(path)
    rows = []
    for i in range(first, last+1):
        m = re.match(r'\s*(input|output)\s+wire\s*(\[[^\]]+\])?\s*(\w+)', lines[i-1])
        if m:
            d, w, n = m.group(1), (m.group(2) or '').strip(), m.group(3)
            rows.append((i, n, d, w, SIG.get(n, '')))
    out = [f'<p>{intro}</p><table class="sig"><tr><th>Line</th><th>Signal</th><th>Dir</th><th>Width</th><th>Meaning</th></tr>']
    for i, n, d, w, t in rows:
        out.append(f'<tr><td class="n">{i}</td><td><code>{n}</code></td><td>{d}</td><td>{esc(w) or "1"}</td><td>{t}</td></tr>')
    out.append('</table>')
    return '\n'.join(out)

def bif_map_table(path, first, last):
    lines = read(path)
    rows = []
    for i in range(first, last+1):
        m = re.search(r'"(\w+):(\w+)"', lines[i-1])
        if m:
            rows.append((i, m.group(1), m.group(2), SIG.get(m.group(1), '1:1 mapping')))
    out = [f'<p>Lines {first}–{last} are one entry per signal, in this order — the BIF\'s logical name on the left, your Verilog pin on the right. They happen to be identical, which is why the map looks repetitive; the table explains each one.</p>',
           '<table class="sig"><tr><th>Line</th><th>BIF signal</th><th>Verilog pin</th><th>Meaning</th></tr>']
    for i, a, b, t in rows:
        out.append(f'<tr><td class="n">{i}</td><td><code>{a}</code></td><td><code>{b}</code></td><td>{t}</td></tr>')
    out.append('</table>')
    return '\n'.join(out)

# =====================================================================
# COUNTER RTL
# =====================================================================
CN = {}
def n(line, *text): CN[line] = ' '.join(text)
n(1,'File header. Every hardware file here opens by saying what it is and why it exists — you will read this at 2 a.m. six months from now.')
n(3,'The root-cause note: the bug this file fixes. The MSS master is 64-bit; the interconnect splits a read to this 32-bit slave into a two-beat burst. The first version answered only <code>LEN==0</code> and hung the bus. Writing the reason into the file is part of the fix.')
n(9,'Register map summary: COUNTER at 0x00, BASE at 0x04, IRQ_STATUS at 0x08 (write-1-to-clear), HEARTBEAT at 0x0C.')
n(12,'Protocol scope: any LEN accepted, each beat\'s address honoured, RLAST/BVALID on the final beat. Unmapped <i>single-beat</i> reads get SLVERR; filler beats inside a longer burst get OKAY/0.')
n(15,'<code>`default_nettype none</code>: any undeclared identifier becomes a compile error instead of an implicit 1-bit wire. This is the single most valuable line in the file for a Verilog beginner; restore the default at line 261.')
n(17,'Module declaration — the port list is the contract that Chapter 13 wraps into a SmartDesign component.')
n(73,'Offset of COUNTER. Only the low byte matters: the crossbar already selected this slave by the upper bits.')
n(74,'Offset of BASE. Writable; a write <b>adds</b> to the current value (stage 2).')
n(76,'Offset of HEARTBEAT: free-running at the bus clock. Not in the original spec — added because "counter reads 0" is ambiguous while "heartbeat frozen" is not.')
n(77,'AXI OKAY response encoding (2 bits).')
n(78,'SLVERR = <code>2\'b10</code>. The first version used <code>2\'b01</code>, which is actually EXOKAY — a real bug, caught while writing this book and fixed on 13 Dec.')
n(81,'Terminal count: 125,000,000 − 1 clock edges = one second at 125 MHz. 27 bits is the smallest width that holds 134,217,728.')
n(82,'The divider\'s state register.')
n(83,'Combinational equality: high for exactly one cycle per second. This is the "tick".')
n(84,'All state updates on the rising edge; asynchronous, active-low reset.')
n(85,'Reset the divider to zero.')
n(86,'Wrap at the terminal count — that wrap is the tick.')
n(87,'Otherwise count up by one.')
n(91,'COUNTER: 32 bits, read-only to software, incremented by the tick.')
n(92,'HEARTBEAT: increments every clock; any two reads differ.')
n(93,'BASE: read/write. Its reset and its writes live in the write block (lines 189/207) — still exactly one always block drives it, which is what matters.')
n(95,'One block owns <code>counter</code> and <code>heartbeat</code>. Splitting a register across two always blocks is how you get a multi-driven net (Chapter 14, bug 1).')
n(96,'Reset branch.')
n(97,'Both registers clear on reset.')
n(98,'')
n(100,'Count only on the 1 Hz tick. This line is the entire "counter" feature.')
n(101,'Heartbeat counts every clock — free-running, unreadable as a constant.')
n(106,'<code>ARREADY = !rd_busy</code>: advertise readiness only when idle. Tying it high (as the first version did) lets a second address be consumed and silently dropped in the middle of a burst.')
n(107,'An address is accepted when VALID and READY meet on a clock edge.')
n(108,'A read beat is transferred when RVALID and RREADY meet.')
n(110,'High while a burst still owes beats. Blocks new addresses and drives ARREADY.')
n(111,'Drives RVALID.')
n(112,'Drives RLAST (true only on the final beat).')
n(113,'Drives RDATA.')
n(114,'Drives RRESP.')
n(115,'Registered RID — the ARID echo.')
n(116,'Registered RUSER. Unused, but every output must be driven.')
n(117,'Address of the next beat; advances by 4.')
n(118,'Beats remaining, including the one about to be presented.')
n(119,'Was this burst single-beat? Decides SLVERR vs OKAY for an unmapped offset.')
n(120,'ARID captured at the address handshake; it must stay stable for every beat of the burst.')
n(124,'Reset every read-side register to a known state.')
n(125,'')
n(126,'')
n(129,'RVALID is a one-cycle pulse: drop it the cycle after the beat is taken.')
n(132,'Accept a new read only when idle (ARREADY already enforces this; the check makes it explicit).')
n(133,'Latch the start address.')
n(134,'LEN is "beats minus one", so store LEN+1.')
n(135,'Latch the ID for echoing on every beat.')
n(136,'Remember whether it was single-beat — see line 152.')
n(137,'Mark busy until the last beat is presented.')
n(141,'Generate the next beat whenever we owe one and none is currently presented.')
n(142,'Assert RVALID.')
n(143,'RLAST exactly when one beat remains.')
n(144,'Echo the ID on every beat.')
n(145,'Echo RUSER.')
n(146,'Decode the low byte of the beat address.')
n(147,'COUNTER answers with the counter value, OKAY.')
n(148,'BASE answers with the base value, OKAY.')
n(150,'HEARTBEAT answers with the free-running value, OKAY.')
n(151,'Unmapped offset: return zero…')
n(152,'…and pick the response. A lone access gets SLVERR (an honest error). A filler beat inside a longer burst gets OKAY, because the CPU may legitimately read past the end of the register block in one burst, and erroring mid-burst would abort the whole access.')
n(154,'Advance the beat address by 4 bytes (INCR, 32-bit beats).')
n(155,'If this was the final beat…')
n(156,'…stop being busy…')
n(157,'…and clear the count.')
n(159,'Otherwise one fewer beat remains.')
n(165,'Drive the channel outputs from registers only — no combinational path from input to output, so timing is trivial and the interconnect sees a clean registered slave.')
n(166,'')
n(167,'')
n(168,'')
n(169,'')
n(170,'')
n(173,'<code>AWREADY = !wr_busy</code>: accept an address only when not already collecting data.')
n(174,'<code>WREADY = wr_busy</code>: take data beats only after an address is latched. This pairing is what stops a master that presents AW and W in the same cycle (legal AXI) from having its beat counted as sent and then dropped.')
n(175,'Address accepted when VALID/READY meet.')
n(176,'Data beat accepted when VALID/READY meet.')
n(178,'High between the address handshake and WLAST.')
n(179,'Address of the current data beat.')
n(180,'AWID captured at the address handshake.')
n(181,'Did the starting address name a register we implement? Decides OKAY vs SLVERR for the whole write.')
n(182,'Drives BVALID.')
n(183,'Drives BRESP.')
n(184,'Drives BID.')
n(185,'Drives BUSER.')
n(189,'Reset. BASE resets here because this block is its only driver.')
n(190,'Optimistic default, corrected at every address handshake.')
n(191,'')
n(193,'The B response is a single-cycle pulse.')
n(195,'Address handshake.')
n(196,'Latch the beat address.')
n(197,'Latch the write ID.')
n(198,'Does the start address decode? Line 198–201 is one expression across four lines.')
n(199,'')
n(201,'')
n(202,'Start collecting data beats.')
n(205,'Data-beat handshake.')
n(207,'Only BASE is writable. Writes to COUNTER and HEARTBEAT are accepted and acknowledged OKAY but change nothing — that is what "read-only register" means at the bus level.')
n(208,'Apply only the bytes the master strobed. A byte store must not disturb the other lanes.')
n(209,'')
n(210,'')
n(211,'')
n(213,'Advance to the next beat\'s address.')
n(214,'On the final data beat…')
n(215,'…stop collecting…')
n(216,'…raise BVALID for one cycle…')
n(217,'…echo the write ID…')
n(218,'…echo the user sideband…')
n(219,'…and report OKAY if the start address decoded, SLVERR otherwise.')
n(225,'Drive the B channel from registers.')
n(226,'')
n(227,'')
n(228,'')
n(251,'Simulation-only VCD dump, fenced by <code>synthesis translate_off/on</code> so it can never reach the netlist; enabled with <code>+dump</code>.')
n(252,'')
n(253,'')
n(254,'')
n(255,'')
n(256,'')
n(259,'End of module.')
n(261,'Restore the default nettype so files compiled after this one are unaffected.')
n(75,'The interrupt status offset — 0x08 was unmapped before this change. Reading it returns the pending bit; writing 1 with a byte strobe clears it (write-1-to-clear). The driver acknowledges the interrupt through this register.')
n(94,'The interrupt state — a single bit, not a counter. Set by every 1 Hz increment and held until a write-1-to-clear to 0x08. Because it is held, a slow driver cannot miss an increment; this is the level that appears on the IRQ output.')
n(149,'Reading 0x08 returns the pending bit in bit 0; the upper 31 bits read as 0. Always OKAY — unlike a read of an unmapped single-beat address, this offset is valid.')
n(230,'The interrupt block. Three ideas carry it: IRQ is a level, not a pulse (the MSS TRM requires a source to stay asserted until it is serviced); irq_pending is set by each increment and cleared only by software; and the set dominates a simultaneous clear, so an increment arriving in the same cycle as a clear is never lost. Enable comes from the PLIC and the driver, so there is no counter-side enable mask.')
n(236,'The write-1-to-clear condition: a write beat that is accepted (w_accept), targets 0x08, has byte strobe 0 set, and data bit 0 set. Only that exact write clears the pending bit.')
n(243,'The clear branch. Note the order: the set (tick_1hz) is tested first, so when an increment and a clear coincide, the set wins and the bit stays high — the next poll still sees it. That is the set-dominates-clear guarantee.')
n(247,'IRQ is simply the pending level — no pulse shaping, no enable mask. It drives MSS_INT_F2M[1], which the PLIC presents as IRQ 119.')

# =====================================================================
# DEBUG SLAVE
# =====================================================================
DB = {}
def d(line, *text): DB[line] = ' '.join(text)
d(1,'Purpose, stated up front: a separate always-answering slave whose reads return a fixed signature. This is the instrument that separates "the design is not loaded" from "this peripheral is broken".')
d(2,'It lives at 0x60030000 on interconnect slave3 — a fresh address, so it cannot be confused with the counter.')
d(3,'Every read returns <code>0xCAFEBABE</code>: unlikely to appear by accident, and recognisable at a glance.')
d(4,'Interpretation table: signature ⇒ design loaded and the burst path works; wedge ⇒ design not loaded. Two hypotheses, one discriminating measurement.')
d(7,'Burst-capable like the DMA, so it cannot itself become the thing that hangs the bus.')
d(9,'Same <code>default_nettype none</code> discipline as the counter.')
d(11,'Same 44-signal port list as the counter — required because the BIF maps all of them. Names and widths must match exactly; SmartDesign connects by name.')
d(59,'The signature value.')
d(62,'<code>ARREADY = !rd_busy</code>: same readiness discipline as the counter (fixed at the same time). Tying it high would let a second address be consumed mid-burst.')
d(63,'Declarations: busy flag, the RVALID pulse, RLAST, beats remaining, the ID echo, and the data register.')
d(64,'')
d(65,'')
d(66,'')
d(67,'')
d(68,'')
d(69,'Address accepted when VALID/READY meet.')
d(70,'Beat transferred when RVALID/RREADY meet.')
d(73,'Reset the read FSM.')
d(74,'')
d(75,'')
d(77,'Drop RVALID after the beat is taken (one-cycle pulse).')
d(78,'Accept an address only when idle — same shape as the counter.')
d(79,'Mark busy.')
d(80,'Store LEN+1 beats to return.')
d(81,'Latch the ID for echoing.')
d(83,'Present a beat whenever we owe one.')
d(84,'Assert RVALID.')
d(85,'RLAST on the final beat.')
d(86,'<b>Always MAGIC</b>, regardless of address. That is the whole point: this slave cannot fail to answer.')
d(87,'Last beat: stop. Otherwise…')
d(88,'…count down.')
d(93,'RID echoes the captured ARID.')
d(94,'RDATA is always the signature.')
d(95,'RRESP is hard-wired OKAY — this slave never errors.')
d(96,'RLAST from the FSM.')
d(97,'RVALID from the FSM.')
d(98,'RUSER tied 0.')
d(101,'Write address: accept immediately. The debug slave ignores write data entirely, so there is nothing to protect; this is deliberately simpler than the counter.')
d(102,'Write data: accept immediately for the same reason.')
d(103,'Declarations for the B response.')
d(104,'')
d(105,'')
d(106,'B beat taken when BVALID/BREADY meet.')
d(107,'A write completes on the beat marked WLAST.')
d(110,'Reset the response registers.')
d(111,'')
d(113,'Clear BVALID after the response is taken.')
d(114,'Latch the ID (and sideband) at the address handshake.')
d(115,'Raise BVALID once the final data beat has arrived.')
d(119,'BID: the latched AWID.')
d(120,'BRESP: always OKAY.')
d(121,'BVALID from the register.')
d(122,'BUSER from the latch.')
d(124,'End of module.')
d(126,'Restore the default nettype.')

# =====================================================================
# Tcl notes
# =====================================================================
CT = {}
def c(line, *text): CT[line] = ' '.join(text)
c(1,'Header: what this component is, and which pattern it copies (the APB pass-through).')
c(9,'Protocol scope. This comment was stale for a day — it still said "single-beat only" after the RTL became burst-capable. Comments rot; when you change behaviour, change the header in the same commit.')
c(13,'<b><code>create_hdl_core</code></b> declares the Verilog module as a library component. <code>-file</code> is the path <i>inside the project</i> (copied there by <code>import_files</code>), <code>-module</code> must match the <code>module</code> line, <code>-library work</code> is the default library, <code>-package {}</code> is required and empty for user RTL.')
c(15,'<b><code>hdl_core_add_bif</code></b> attaches the bus interface. <code>-bif_definition</code> is <code>name:vendor:library:role</code> — <b>not</b> a VLNV. That asymmetry with <code>sd_create_bif_port -port_bif_vlnv</code> costs an iteration every time.')
c(16,'<code>AXI4:AMBA:AMBA4:slave</code>: name AXI4, vendor AMBA, library AMBA4, role slave. This is the exact BIF the interconnect\'s slave ports expose.')
c(17,'A name for this interface instance. Just <code>AXI4SLAVE</code> here; it becomes the pin you connect in the SmartDesign.')

DT = {}
def t(line, *text): DT[line] = ' '.join(text)
t(1,'Header: what this slave is and what it proves.')
t(2,'It mirrors the counter\'s component declaration exactly — same commands, same BIF, different module. That is the recipe repeating.')
t(3,'Where it connects: interconnect slave3 at 0x60030000.')
t(5,'Declare the module as a component.')
t(7,'Attach the same full-AXI4 BIF.')

HS = {}
def h(line, *text): HS[line] = ' '.join(text)
h(1,'Comment: this file is the project\'s HDL manifest.')
h(2,'The reference design\'s own APB arbiter.')
h(3,'The reference design\'s APB pass-through.')
h(4,'Our counter. <b>If this line is missing, <code>create_hdl_core</code> fails with a misleading "you must specify the file parameter" error</b> — it means "file not in the project", not "bad Tcl".')
h(5,'The diagnostic slave. Same rule.')

RC = {}
def r(line, *text): RC[line] = ' '.join(text)
r(1,'Recursive export: source every Tcl in dependency order, building bottom-up. This is the list the flow actually executes.')
r(4,'Step 1: import the HDL files (the manifest above).')
r(5,'Compile the design hierarchy so the imported modules exist.')
r(8,'Component definitions come next…')
r(9,'')
r(10,'Our counter component. It must be sourced <b>before</b> FIC_0_PERIPHERALS.tcl, because that file instantiates it.')
r(11,'Our debug slave component — same rule.')
r(12,'Rebuild the hierarchy with the new components available.')
r(15,'Then the catalog components and the designs that use them.')
r(23,'<code>FIC_0_PERIPHERALS.tcl</code> instantiates the counter and debug slaves; everything it needs must already be defined.')

FP = {}
def f(line, *text): FP[line] = ' '.join(text)
f(223,'Instantiate the counter. <b><code>sd_instantiate_hdl_core</code></b>, not <code>sd_instantiate_component</code>: components made with <code>create_hdl_core</code> use the hdl_core command. <code>-hdl_core_name</code> is the module name; <code>-instance_name</code> is what the wiring refers to.')
f(224,'')
f(226,'Same for the diagnostic slave. Two identical blocks, two different addresses — the pattern repeats.')
f(227,'')
f(232,'Clock fan-out: one <code>ACLK</code> net to every component in the subsystem. Our slaves simply join the existing list.')
f(233,'Reset fan-out. Note the case: the <b>net</b> is <code>ARESETN</code>; our <b>pin</b> is <code>ARESETn</code> (lowercase n) because that is how the Verilog port is spelled. Pin names are case-sensitive and must match the module exactly.')
f(244,'The actual AXI connection: interconnect slave port 2 to the counter\'s BIF. This single line is the data path the CPU uses at 0x60020000.')
f(245,'Interconnect slave port 3 to the debug slave — the 0x60030000 tap.')

FI = {}
def i(line, *text): FI[line] = ' '.join(text)
i(1133,'<b>NUM_SLAVES</b>: how many slave ports the core physically exposes. The address table can configure 32, but only this many exist as connectable pins. We went 2 → 3 (counter) → 4 (debug). If <code>sd_connect_pins</code> reports <code>Pin \'\' does not exist</code>, this is the first thing to check.')
i(1134,'Threads for the crossbar\'s internal arbitration. Not related to build parallelism.')
i(1140,'Slave 0 is the DMA controller. 32-bit data.')
i(1142,'Its decode range: 0x60010000–0x6001ffff.')
i(1145,'Start address. End − start + 1 = 64 KiB.')
i(1147,'TYPE 1 is what the reference design uses for this connected AXI target; we matched it. (TYPE semantics are not documented in the file — record what works.)')
i(1150,'Slave 1 is MSS_LSRAM: 64-bit.')
i(1152,'4 KiB range at 0x60000000.')
i(1155,'Start address.')
i(1157,'TYPE 0 for the SRAM in the reference design.')
i(1160,'<b>Slave 2 is our counter.</b> 32-bit, matching the RTL\'s 32-bit data ports.')
i(1162,'End address 0x60020470 — the real decoded range. It is <i>not</i> rounded up to 4 KiB; the device tree must use this number too.')
i(1165,'Start address 0x60020000.')
i(1167,'TYPE 1, matching the DMA controller\'s connected-target setting.')
i(1170,'<b>Slave 3 is the debug slave.</b> The reference design had this port configured at 0x18000000, 64-bit, unused; we re-pointed it rather than inventing a new port.')
i(1172,'4 KiB is plenty for one signature register.')
i(1175,'Start address 0x60030000.')
i(1177,'TYPE 1.')

# =====================================================================
# scripts
# =====================================================================
BF = {}
def b(line, *text): BF[line] = ' '.join(text)
b(1,'Shebang and one-line purpose.')
b(3,'Runs on the build machine (Xeon). The licence comes from the thinkpad over the network.')
b(6,'Each stage is a separate Libero invocation. They could be one script run, but separate invocations make failures attributable and let you re-run only the stage that broke.')
b(9,'Timing note: synthesis ~5 min (parallel), P&R ~14 min (serial routing), export ~17 min. Budget ~40 minutes and do not babysit it.')
b(12,'The stale-project warning. This is the trap that cost two days: the flow opens an existing project and ignores your Tcl edits.')
b(15,'Positive check: grep the synthesis log for a symbol you added. Zero hits means it is not in the build, whatever the log says.')
b(18,'<code>set -u</code>: fail on undefined variables rather than silently expanding to empty (which would produce a build with no project name).')
b(19,'Resolve the repo root from the script\'s own location, so the script works from any cwd.')
b(22,'Licence server. Default matches this lab; override with an environment variable elsewhere.')
b(23,'Libero binary. Override for a different install.')
b(24,'The top-level Tcl that rebuilds the design.')
b(25,'Stage argument, default all.')
b(27,'Fail early with a clear message rather than a mysterious xvfb error.')
b(31,'<code>run_stage</code>: one stage = one Libero run with a named log and START/END timestamps. The timestamps are what let you tell "still working" from "hung".')
b(32,'')
b(33,'')
b(34,'')
b(37,'Print what is about to happen — which Libero, which repo — before a 40-minute run.')
b(38,'')
b(39,'')
b(40,'Warn if a project directory already exists; the flow will re-use it.')
b(46,'<code>synth</code>: Verilog → gate-level netlist. Check for errors and that your module appears.')
b(47,'<code>pnr</code>: place and route. Check worst slack is positive.')
b(48,'<code>fpe</code>: HSS update + export the FlashPro job. Produces MPFS_DISCOVERY.job.')
b(50,'<code>all</code>: the three-stage rebuild used in this project.')
b(51,'')
b(52,'')
b(53,'')
b(54,'Show the job\'s timestamp and size — the cheapest proof that this run produced a new artifact.')

FL = {}
def g(line, *text): FL[line] = ' '.join(text)
g(3,'Runs on the thinkpad: it owns the FlashPro5 and the licence server.')
g(4,'The job contains FABRIC + SNVM. Programming resets the SoC; the fabric is re-configured from sNVM at boot, which is why the design survives.')
g(5,'Expect SSH to drop for 60–90 seconds. That is normal, not a failure.')
g(10,'Default job path; override with an argument or environment.')
g(11,'Libero\'s bin directory on the thinkpad.')
g(12,'The FPExpress Tcl driver. It ships with Libero\'s SmartHLS examples; it is the documented way to run FPExpress headless.')
g(13,'Scratch directory for FPExpress\'s project files.')
g(14,'Log file, beside the job by default.')
g(15,'Licence for FPExpress, local to the thinkpad.')
g(17,'Refuse to start without the inputs, rather than failing halfway through.')
g(18,'')
g(21,'Fresh scratch directory each run — FPExpress refuses to reuse one with stale state.')
g(22,'')
g(23,'Run FPExpress under Xvfb (it still needs an X display), passing the job, useSPI=0, scratch dir, and part number.')
g(24,'')
g(25,'')
g(26,'')
g(27,'')
g(29,'Success criterion: the log contains PROGRAM PASSED. Anything else is a failure; do not assume it worked because the exit code was 0.')

# =====================================================================
# build the page
# =====================================================================
P = []
A = P.append

A('''<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Ch 15 — The Cookbook — PolarFire FIC0/AXI Tutorial Book</title>
<link rel="stylesheet" href="book.css"><link rel="stylesheet" href="viewer.css">
<style>
table.lines{width:100%;border-collapse:collapse;font-size:.82rem;margin:.6rem 0 1.4rem}
table.lines th{font-size:.75rem;text-transform:uppercase;letter-spacing:.03em}
table.lines td{border:1px solid var(--border);padding:.28rem .45rem;vertical-align:top}
table.lines td.n{width:3.4rem;text-align:right;color:var(--muted);font-family:ui-monospace,monospace;white-space:nowrap}
table.lines td.c{background:var(--code);font-family:ui-monospace,monospace;font-size:.78rem;white-space:pre;width:46%}
table.lines td.c pre{margin:0;padding:0;background:none;border:0;font-size:inherit;line-height:1.35}
table.lines td.note{font-size:.85rem}
table.sig{width:100%;border-collapse:collapse;font-size:.82rem;margin:.6rem 0 1.4rem}
table.sig td,table.sig th{border:1px solid var(--border);padding:.25rem .45rem;vertical-align:top}
table.sig td.n{width:3.2rem;text-align:right;color:var(--muted);font-family:ui-monospace,monospace}
.step{border-left:4px solid var(--accent);padding-left:.9rem;margin:2rem 0 1rem}
.step .goal{color:var(--muted);font-size:.92rem}
.check{border:1px solid var(--border);border-left:4px solid var(--ok);background:var(--okbg);border-radius:6px;padding:.6rem .9rem;margin:.8rem 0;font-size:.9rem}
</style></head><body><div class="wrap">
<h1>Chapter 15 — The Cookbook: one peripheral, every line</h1>
<p class="sub">A living recipe. Every line this project adds, in the order you would write it, with what it does, why it is needed, and how it works. Line numbers are pinned to commit <code>ac33d0b</code> on branch <code>counter-peripheral</code>.</p>

<div class="fact"><b>This chapter is maintained, not finished.</b> When the design changes, update the affected listing and add a dated entry to the <a href="#changelog">change log</a> at the bottom. Newcomers should be able to build and extend the peripheral from this page alone.</div>

<h2 id="how">How to use it</h2>
<ol>
<li>Read the steps in order once. They follow the dependency order of the design, not the order the facts were discovered.</li>
<li>Each step has a <b>goal</b>, the <b>file</b> (linked to GitHub at a pinned commit), the <b>annotated listing</b>, and a <b>check</b> — how you know it worked before moving on.</li>
<li>Every code row is one line, or one contiguous comment block. The "line" column matches the GitHub link exactly.</li>
<li>When you change something, use the <a href="#maintenance">maintenance map</a> to see what else must change in the same commit.</li>
</ol>

<h2 id="provenance">Provenance: which branch, which commit</h2>
<table>
<tr><th>Ref</th><th>What it is</th></tr>
<tr><td>upstream</td><td><code>polarfire-soc/polarfire-soc-discovery-kit-reference-design</code>, tag <code>v2026.10</code>, commit <code>a84023d1</code> — Microchip's design, untouched.</td></tr>
<tr><td>fork</td><td><code>tck16066/polarfire-soc-discovery-kit-reference-design</code>, branch <b><code>counter-peripheral</code></b> — everything in this chapter is the <i>delta</i> over upstream.</td></tr>
<tr><td>pin</td><td><code>ac33d0b</code> — the commit these listings and links were generated from. The branch moves; the links do not.</td></tr>
</table>
<pre><code>git clone -b counter-peripheral \\
  git@github.com:tck16066/polarfire-soc-discovery-kit-reference-design.git
cd polarfire-soc-discovery-kit-reference-design
git checkout ac33d0b          # exact tree this chapter describes</code></pre>
<p>Links use this URL shape, so you can always jump to the current file:
<code>github.com/tck16066/.../blob/ac33d0b/&lt;path&gt;#L&lt;first&gt;-L&lt;last&gt;</code>.
The branch view is <a href="BASE/tree/BR">BASE/tree/BR</a> and the commit list is <a href="BASE/commits/BR">BASE/commits/BR</a>.</p>

<h2 id="map">The five places a peripheral lives</h2>
<p>Adding a peripheral is not one edit; it is five files that must agree. This is the map; the steps below take them in dependency order. The right-hand column is what breaks if you skip one.</p>
<table>
<tr><th>#</th><th>File</th><th>Role</th><th>If you skip it</th></tr>
<tr><td>1</td><td><code>script_support/hdl/counter_axi_slave.v</code></td><td>The RTL: registers and the AXI contract.</td><td>Nothing to connect.</td></tr>
<tr><td>2</td><td><code>script_support/hdl_source.tcl</code> + <code>MPFS_DISCOVERY_KIT_recursive.tcl</code></td><td>Registers the <code>.v</code> file with the project and executes the component Tcls.</td><td><code>create_hdl_core</code> fails with a misleading error, or the component Tcl never runs.</td></tr>
<tr><td>3</td><td><code>script_support/components/COUNTER_AXI_SLAVE.tcl</code></td><td>Wraps the module as a component with a bus interface.</td><td>The block diagram has no block to place.</td></tr>
<tr><td>4</td><td><code>script_support/components/FIC_0_PERIPHERALS.tcl</code></td><td>Instantiates the component and wires clock, reset, AXI.</td><td>The component exists but is not in the design.</td></tr>
<tr><td>5</td><td><code>script_support/components/FIC0_INITIATOR.tcl</code></td><td>Gives the slave port an address range and exposes it.</td><td>Traffic is decoded to nothing — reads hang the CPU.</td></tr>
</table>
<p>Plus the Tcl that sources #2 (<code>MPFS_DISCOVERY_KIT_recursive.tcl</code>) — the sixth edit, covered in step 3.</p>
'''.replace('BASE',BASE).replace('BR',BR))

# ---------------- Step 1 RTL ----------------
A(f'''<div class="step"><h2 id="step-rtl">Step 1 — Write the RTL: <code>counter_axi_slave.v</code></h2>
<p class="goal">Goal: a 32-bit register file that speaks AXI4 well enough that the CPU can read it, and that cannot hang the bus.</p></div>
<p><a href="{gh('script_support/hdl/counter_axi_slave.v')}">counter_axi_slave.v on GitHub</a> (261 lines). Four registers, one 1 Hz timebase, a burst-capable read path and a burst-capable write path. Read it top to bottom; every line is here.</p>
<h3>1.1 Header and module contract (lines 1–17)</h3>''')
A(table('counter_axi_slave.v',1,17,CN))
A('<h3>1.2 The port list (lines 17–71)</h3>')
A(port_table('counter_axi_slave.v',17,71,
   'One signal per line, in channel order: AW, W, B, AR, R. The names and widths are not a style choice — they are the AXI4 interface definition, and the component wrapper in step 2 maps them by name. The table explains each signal once; the RTL bodies below refer back to them.'))
A('<h3>1.3 Register map and response codes (lines 73–78)</h3>')
A(table('counter_axi_slave.v',73,78,CN))
A('<h3>1.4 The 1 Hz timebase (lines 80–88)</h3>')
A(table('counter_axi_slave.v',80,88,CN))
A('<h3>1.5 The registers (lines 90–103)</h3>')
A(table('counter_axi_slave.v',90,103,CN))
A('<h3>1.6 Read path: address in, bursts out (lines 105–170)</h3>')
A(table('counter_axi_slave.v',105,170,CN))
A('<h3>1.7 Write path: address, byte-strobed data, one response (lines 172–228)</h3>')
A(table('counter_axi_slave.v',172,228,CN))
A('<h3>1.8 The interrupt: a level held until it is serviced (lines 230–247)</h3>')
A(table('counter_axi_slave.v',230,247,CN))
A('<h3>1.9 Simulation-only block and file end (lines 249–261)</h3>')
A(table('counter_axi_slave.v',249,261,CN))
A('''<div class="check"><b>Check before moving on:</b> <code>iverilog -t null -Wall counter_axi_slave.v</code> exits 0.
Then run both testbenches (step 9). If the RTL is wrong, every later step faithfully builds the wrong thing — and you will spend the time in the least debuggable layer.</div>''')

# ---------------- Step 2 wrap ----------------
A(f'''<div class="step"><h2 id="step-import">Step 2 — Register the files: <code>hdl_source.tcl</code> and the recursive Tcl</h2>
<p class="goal">Goal: make the tooling aware of the new files, in the two independent places it looks. Do this before wrapping: <code>create_hdl_core</code> can only see files that were imported.</p></div>
<p><a href="{gh('script_support/hdl_source.tcl')}">hdl_source.tcl</a> — the HDL manifest. Libero copies each listed file into the project; nothing is compiled yet.</p>''')
A(table('hdl_source.tcl',1,5,HS))
A(f'<p><a href="{gh('script_support/MPFS_DISCOVERY_KIT_recursive.tcl')}">MPFS_DISCOVERY_KIT_recursive.tcl</a> — the execution order. Component Tcls are only run if they are sourced here, and must come before the file that instantiates them.</p>')
A(table('MPFS_DISCOVERY_KIT_recursive.tcl',1,13,RC))
A('''<div class="check"><b>Check:</b> the synthesis log shows your file being read (<code>Reading file '…/hdl/counter_axi_slave.v'</code>) and the component being created. Both registrations are cheap; forgetting one is expensive because the error names the wrong thing.</div>''')

A(f'''<div class="step"><h2 id="step-wrap">Step 3 — Wrap it as a component: <code>COUNTER_AXI_SLAVE.tcl</code></h2>
<p class="goal">Goal: turn a Verilog file into a block with a declared AXI interface, so the SmartDesign can place and wire it.</p></div>
<p><a href="{gh('script_support/components/COUNTER_AXI_SLAVE.tcl')}">COUNTER_AXI_SLAVE.tcl on GitHub</a> (62 lines). Two commands do the work; the other 44 lines are the signal map.</p>''')
A(table('COUNTER_AXI_SLAVE.tcl',1,17,CT))
A('<h3>2.1 The signal map (lines 18–62)</h3>')
A(bif_map_table('COUNTER_AXI_SLAVE.tcl',18,62))
A('''<div class="check"><b>Check:</b> the synthesis log contains
<code>Core has been created successfully from 'counter_axi_slave'</code>.
If instead you see <i>"you must specify either the 'file' parameter…"</i>, the file is not in <code>hdl_source.tcl</code> — see step 2.</div>''')

# ---------------- Step 3 import ----------------
# ---------------- Step 4 instantiate ----------------
A(f'''<div class="step"><h2 id="step-instantiate">Step 4 — Place and wire it: <code>FIC_0_PERIPHERALS.tcl</code></h2>
<p class="goal">Goal: put the component inside the subsystem and connect clock, reset, and AXI.</p></div>
<p>Excerpt from <a href="{gh('script_support/components/FIC_0_PERIPHERALS.tcl',219,252)}">FIC_0_PERIPHERALS.tcl lines 219–252</a>. The surrounding lines are the reference design's existing components; the rows with explanations are the ones this project adds or edits.</p>''')
A(table('FIC_0_PERIPHERALS.tcl',219,252,FP))
A('''<div class="check"><b>Check:</b> design generation completes without <code>SDCTRL05: Pin '' does not exist</code>.
That error means the interconnect is exposing fewer ports than you are connecting — raise <code>NUM_SLAVES</code> (step 5).</div>''')

# ---------------- Step 5 address ----------------
A(f'''<div class="step"><h2 id="step-address">Step 5 — Give the port an address: <code>FIC0_INITIATOR.tcl</code></h2>
<p class="goal">Goal: make the crossbar decode 0x60020000 (counter) and 0x60030000 (debug) and physically expose those ports.</p></div>
<p>Excerpt from <a href="{gh('script_support/components/FIC0_INITIATOR.tcl',1133,1177)}">FIC0_INITIATOR.tcl lines 1133–1177</a>. This file is 1,461 lines of generated parameters; these are the only lines this project touches. The map is <b>identity</b>: the numbers here are the same numbers Linux uses (Chapter 11).</p>''')
A(table('FIC0_INITIATOR.tcl',1133,1177,FI))
A('''<div class="check"><b>Check:</b> in the generated project, the interconnect has <code>AXI4mslave2</code> and <code>AXI4mslave3</code> pins
(<code>grep -c AXI4mslave3</code> on the generated <code>FIC0_INITIATOR.v</code>). Configured address ranges alone do not create pins.</div>''')

# ---------------- Step 6 build ----------------
A(f'''<div class="step"><h2 id="step-build">Step 6 — Build: <code>scripts/build_fpga.sh</code></h2>
<p class="goal">Goal: three headless Libero stages, each with a check you can make in seconds.</p></div>
<p><a href="{gh('scripts/build_fpga.sh')}">build_fpga.sh on GitHub</a> (59 lines). Run it on the build machine; the licence comes from the thinkpad.</p>''')
A(table('build_fpga.sh',1,59,BF))
A('''<div class="check"><b>Checks, in order:</b> the log says <b>"Creating a new project"</b> (not "Opening project"); the synthesis log contains your module name; worst slack is positive (3.856 ns was recorded at the burst build; 125 MHz has an 8 ns period); a new <code>MPFS_DISCOVERY.job</code> exists with today's timestamp. If any of these is missing, stop — the board cannot tell you what the log already did.</div>''')

# ---------------- Step 7 flash ----------------
A(f'''<div class="step"><h2 id="step-flash">Step 7 — Flash: <code>scripts/flash_board.sh</code></h2>
<p class="goal">Goal: write FABRIC + SNVM over JTAG and know it worked.</p></div>
<p><a href="{gh('scripts/flash_board.sh')}">flash_board.sh on GitHub</a> (33 lines). Run it on the thinkpad, where the FlashPro5 is attached.</p>''')
A(table('flash_board.sh',1,33,FL))
A('''<div class="check"><b>Check:</b> the log contains <code>PROGRAM PASSED</code>. The SoC resets as part of programming — expect the board to drop off the network and come back in 60–90 s. A missing <code>PROGRAM PASSED</code> is a failure even if the script exited 0.</div>''')

# ---------------- Step 8 verify ----------------
A('''<div class="step"><h2 id="step-verify">Step 8 — Verify from Linux</h2>
<p class="goal">Goal: read the design from the running system, with tests that cannot be confused with each other.</p></div>
<p>From the board (or via the thinkpad as jump host):</p>
<pre><code>devmem2 0x60030000 w     # expect 0xCAFEBABE  -> design loaded, burst path works
devmem2 0x60020000 w     # expect a number that increments once per second
devmem2 0x6002000C w     # expect a different value on every read (heartbeat)</code></pre>
<table>
<tr><th>Observation</th><th>Meaning</th><th>Next move</th></tr>
<tr><td><code>0xCAFEBABE</code> at 0x60030000</td><td>Your fabric is loaded and a burst read completes.</td><td>Trust the counter read; if it misbehaves, the bug is in the counter RTL/address, not in loading.</td></tr>
<tr><td>Counter increments by 1 per second</td><td>Timebase, AXI read path, address decode, and flash all work.</td><td>Move to writes (stage 2) and the driver.</td></tr>
<tr><td>Read hangs (SSH dies, ping survives)</td><td>Nothing answered: wrong address, no slave in the loaded fabric, or a slave that never asserts RVALID.</td><td>Power-cycle; re-check step 5 and the netlist. Do not assume it is the RTL — the same symptom covers "not loaded".</td></tr>
<tr><td>Reads a constant, or the wrong constant</td><td>Aliased memory or the wrong slave answered.</td><td>Confirm the address map; verify an out-of-range address does <b>not</b> answer.</td></tr>
</table>
<div class="check"><b>Power-cycle rule:</b> if the CPU is wedged, the only recovery is a power cycle (AXI has no timeout). <code>poweroff</code> will not run. Cut the plug only after this point, and never during an SD-card write if you can avoid it.</div>''')

# ---------------- Step 9 tests ----------------
A(f'''<div class="step"><h2 id="step-test">Step 9 — Test without hardware</h2>
<p class="goal">Goal: know the protocol logic is right before a 40-minute build.</p></div>
<p>Two testbenches, both plain Verilog and iverilog:</p>
<table>
<tr><th>File</th><th>What it drives</th><th>What it catches</th></tr>
<tr><td><a href="{gh('script_support/hdl/counter_axi_slave_tb.v')}">counter_axi_slave_tb.v</a></td>
<td><code>axi_read</code>/<code>axi_write</code> tasks (lines 110, 141) issuing <b>single-beat</b> transactions; eight tests at lines 201, 229, 251, 276, 297, 325, 354, 370.</td>
<td>Reset values, write/read of BASE, writable-looking read-only registers, SLVERR on a bad offset, ID echo, RLAST, byte strobes, 1 Hz stability.</td></tr>
<tr><td><a href="{gh('script_support/hdl/counter_axi_slave_burst_tb.v')}">counter_axi_slave_burst_tb.v</a></td>
<td><code>axi_write1</code> + <code>axi_read_burst(len)</code> (lines 98, 120): LEN=1, LEN=0, and LEN=3 bursts spanning all four registers or an unmapped hole (tests at lines 163–179).</td>
<td>Beat count, RLAST placement, RID echo, and the burst bug that single-beat tests cannot see.</td></tr>
</table>
<pre><code>cd script_support/hdl
iverilog -o sim  counter_axi_slave.v counter_axi_slave_tb.v       &amp;&amp; vvp sim
iverilog -o bsim counter_axi_slave.v counter_axi_slave_burst_tb.v &amp;&amp; vvp bsim</code></pre>
<div class="hyp"><b>The lesson this pair exists to teach:</b> the first testbench passed all of its checks while the hardware hung, because it only ever drove single beats — the same assumption the RTL made. A test suite and a design written from one mental model share that model's blind spots. When something passes in simulation and fails on silicon, ask <b>what transaction shape the tests never send</b>.</div>
<h3>Adding a test</h3>
<ol>
<li>Copy an existing test block; keep the PASS/FAIL + <code>errors</code> counter pattern.</li>
<li>Drive the DUT through the tasks. Never poke signals directly if a task exists — the task encodes the handshake.</li>
<li>Assert on both data <i>and</i> response/last/ID. A test that only checks data will miss protocol bugs.</li>
<li>Run both benches; a new test that passes on a deliberately broken DUT is not a test.</li>
</ol>''')

# ---------------- Step 10 repeat ----------------
A(f'''<div class="step"><h2 id="step-repeat">Step 10 — The same recipe again: <code>debug_slave.v</code></h2>
<p class="goal">Goal: prove the pattern generalises by building a second slave from it — a diagnostic one.</p></div>
<p>This slave exists to answer one question: <i>is our design on the chip at all?</i> It answers every read with <code>0xCAFEBABE</code>, at a fresh address, and cannot hang the bus. Same five files, same steps — that is the point of the cookbook.</p>
<p><a href="{gh('script_support/hdl/debug_slave.v')}">debug_slave.v on GitHub</a> (126 lines). Ports are identical to the counter, so they are not repeated here.</p>''')
A(table('debug_slave.v',1,9,DB))
A(port_table('debug_slave.v',11,58,
   'The same 44 signals as the counter, same directions and widths. Only the name of the module differs — the BIF maps by name, so any deviation fails at component creation.'))
A(table('debug_slave.v',59,126,DB))
A(f'''<p>Component: <a href="{gh('script_support/components/DEBUG_SLAVE.tcl')}">DEBUG_SLAVE.tcl</a> — identical shape to the counter's wrapper.</p>''')
A(table('DEBUG_SLAVE.tcl',1,10,DT))
A('''<div class="check"><b>Check:</b> same as the counter — lint, then <code>devmem2 0x60030000 w</code> returns exactly <code>0xCAFEBABE</code>.
If an address <i>past</i> the block (0x60031000) also answers, you are seeing aliasing, not your slave.</div>''')

# ---------------- maintenance map ----------------
A(f'''<h2 id="maintenance">Maintenance map — if you change X, also touch Y</h2>
<p>This is the part that keeps the cookbook honest. Every row is a change made in this project or the obvious next one.</p>
<table>
<tr><th>Change</th><th>Also update</th><th>Why</th></tr>
<tr><td>Add or move a register offset in the RTL</td><td><code>counter_axi_slave_tb.v</code> expectations; the driver's register definitions; the book's register table</td><td>Tests and software both hard-code offsets. The device tree only knows the window, not the offsets.</td></tr>
<tr><td>Change the decoded address range</td><td><code>SLAVE*_START_ADDR/END_ADDR</code>; the device tree <code>reg</code>; any scripts that read the old address</td><td>Hardware decode and DT <code>reg</code> must agree byte for byte; over-claiming lets the driver touch unanswered addresses and hang.</td></tr>
<tr><td>Add a new slave</td><td>The five places in the map above; <code>NUM_SLAVES</code>; a new <code>SLAVEn_*</code> block; DT node</td><td>Configured address without an exposed port is dead; an exposed port without a DT node is invisible.</td></tr>
<tr><td>Change the bus clock</td><td><code>CLK_DIV_MAX</code> in the RTL; timing expectations in the book</td><td>The divider is the only place 125 MHz appears in logic.</td></tr>
<tr><td>Change data width (32 ↔ 64)</td><td>RTL port widths; the interconnect <code>SLAVEn_DATA_WIDTH</code>; burst byte counts in tests</td><td>A width mismatch either fails to build or silently truncates.</td></tr>
<tr><td>Stage 3: DIP-switch gating</td><td>Write FSM (<code>BRESP</code> path); add a status register bit; driver error handling; a new test</td><td>Hardware-enforced permission is the point; the driver must surface it (never assume <code>writel()</code> returns an errno).</td></tr>
<tr><td>Change the build flow</td><td><code>scripts/build_fpga.sh</code>; the checks in step 6; the change log below</td><td>The script is the executable documentation of the flow.</td></tr>
</table>

<h2 id="changelog">Change log</h2>
<table>
<tr><th>Date</th><th>Commit</th><th>What changed in this chapter</th></tr>
<tr><td>2026-12-13</td><td><code>ac33d0b</code></td><td>Chapter created. Counter RTL (burst-capable, SLVERR/READY fixes), component wrapper, import list, integration, address parameters, build/flash scripts, both testbenches, debug slave. Line numbers pinned to this commit.</td></tr>
<tr><td>2026-12-27</td><td><code>fe9054e</code></td><td>Counter interrupt: IRQ_STATUS register at 0x08 (read-only, write-1-to-clear) and a level IRQ output wired COUNTER_AXI_SLAVE:IRQ → COUNTER_IRQ → MSS_INT_F2M[1] → PLIC 119. New section 1.8; register map, port list, write path and counter testbench updated; burst testbench adds Test 3b so a burst still crosses an unmapped hole. Line numbers re-pinned to this commit.</td></tr>
</table>

<div class="nav">
<a href="ch14-testing.html">← Chapter 14</a>
<a class="home" href="index.html">⌂ Home</a>
<a href="lessons.html">Field Notes →</a>
</div>
<footer><a class="top" href="index.html">↑ Back to index</a></footer>
</div></body></html>''')

page = '\n'.join(P)
with open(OUT,'w',encoding='utf-8') as f:
    f.write(page)
print("written", OUT, len(page), "bytes")
