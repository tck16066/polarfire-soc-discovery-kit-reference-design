# FPGA Tutorial Book — How to Use

## Viewing the Book

The book includes interactive file viewers that let you click any repo file link to see the actual source code with syntax highlighting.

### Option 1: Use the Local Server (Recommended)

The file viewer requires a local HTTP server because browsers block `fetch()` requests for `file://` URLs due to security restrictions.

**Start the server:**
```bash
cd ~/Desktop/fpga_book
./start-server.sh
```

**Then open in your browser:**
```
http://localhost:8000/index.html
```

The server will print "Serving FPGA book at http://localhost:8000" and stay running. Press `Ctrl+C` to stop it.

### Option 2: View Without the Server

If you just want to read the book without the interactive file viewer:
- Open `index.html` directly in your browser (`file:///Users/trevorkemp/Desktop/fpga_book/index.html`)
- All the text, diagrams, tables, and links between chapters/glossary will work
- Only the repo file links (the ones that open the code viewer) won't work without the server
- You can still manually browse `repo/script_support/components/` in Finder

## What's in Here

- `index.html` — Start here
- `ch01-objective.html` through `ch14-testing.html` — The tutorial chapters
- `ch10-counter-hdl.html` — Chapter 10: The Counter Peripheral in Verilog (the architecture, then every line of `counter_axi_slave.v`)
- `ch15-interrupts.html` — Chapter 15: Interrupts (the MSS interrupt subsystem, F2M lines, PLIC vs. local, and wiring the counter interrupt to Linux)
- `ch16-cookbook.html` — Chapter 16: The living cookbook (every line of the custom design, maintained as the project grows)
- `lessons.html` — Field Notes: the condensed lessons learned (start here on a refresher)
- `session-log.html` — Work journal and current status
- `glossary.html` — Every term defined
- `repo/` — The reference design repository (v2026.10, commit a84023d1)
- `serve.py` + `start-server.sh` — Local server for the interactive viewer

## Troubleshooting

**"Failed to fetch" errors when clicking repo links:**
- You're viewing via `file://` — use the server (Option 1 above)
- Or the server isn't running — start it with `./start-server.sh`

**Port 8000 already in use:**
- Edit `serve.py` and change `PORT = 8000` to a different number (e.g., 8080)
- Then access `http://localhost:8080/index.html`

**Server won't start:**
- Check that Python 3 is installed: `python3 --version`
- Try running directly: `python3 serve.py`
## Replication note (this copy lives inside the design repo)

This directory is the authored book only. Two directories the site links into are
pinned external clones and are deliberately **not** committed here:

- `repo/` — the reference design at tag `v2026.10` (commit `a84023d1`)
- `kernel-dts/` — `linux4microchip/linux`, branch `linux-6.18-mchp`, only
  `arch/riscv/boot/dts/microchip`

To make the in-page file links work locally:

```bash
cd tutorial-book
git clone --depth 1 --branch v2026.10 \
  https://github.com/polarfire-soc/polarfire-soc-discovery-kit-reference-design repo
# kernel-dts: sparse-clone linux4microchip/linux (linux-6.18-mchp), keep
# arch/riscv/boot/dts/microchip only, into kernel-dts/
```

The design changes themselves live at the repository root (`script_support/...`);
the committed build and flash scripts are in `scripts/`.
