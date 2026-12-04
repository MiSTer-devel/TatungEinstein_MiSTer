Tatung Einstein for MiSTer FPGA
===============================

This is the port of the Tatung Einstein TC-01 & 256 for MiSTer FPGA by Pierco (Pierre Cornier).

Insert a DSK file in drive 0 and press CTRL+BREAK (CTRL+TAB or CTRL+Scroll Lock) to load it. Use the `DIR` command to list the files if it's not a bootable disk. If you want to run a COM file, just type the name without the extension and press the [ENTER] key. For XBS basic files, you will need to load the XBasic first (insert the disk and type `XBAS`), then load your XBS file with `LOAD "filename"` and type `RUN`.

Disks are Extended DSK images (40 tracks, 10 sectors of 512 bytes per side, as made by most Einstein tools and archives).

Menu
----

| Page | Option | Notes |
|---|---|---|
| (top) | Pri. disk 0, Disk 1, Disk 2, Disk 3 | Four drives: 0 and 1 internal, 2 and 3 external. |
| (top) | Load ROM | Replaces the MOS ROM (8 or 16 KB) until the core is reloaded. Name it `boot0.rom` (or `boot.rom`) in `games/TatungEinstein` to load it at start-up. |
| Machine | Model | TC-01 or Einstein 256. |
| Machine | Language | 256 only: the DIP switches the MOS reads (English, ASCII, German, Spanish). |
| Video | Video standard | PAL (50 Hz, the UK machines) or NTSC (60 Hz). On the 256 it is also the DIP switch the MOS reads. |
| Video | Border | TC-01 only: show the overscan border. |
| Video | Aspect ratio, Scale, Scandoubler Fx | Standard MiSTer video options. HQ2x is TC-01 only. |
| Input | Keyboard layout | Einstein or PC, see Keys. |
| Input | Joystick, Swap Alt/Win keys | |
| Advanced | Diagnostic ROM | TC-01 only. |
| Advanced | Load ROM 2 (I024) | TC-01 only: a ROM for the second socket at 4000h (8 or 16 KB), instead of the diagnostic ROM. `boot1.rom` loads at start-up. |

Safedata's FlexiDOS 2.2 (a second-socket ROM that sets each drive to 40 or 80 tracks, single or double sided) needs MOS 1.21: put MOS 1.21 in `boot0.rom` and FlexiDOS in `boot1.rom`.

Changes to the model, the DIP switches and the diagnostic ROM are applied at the next reset ("Apply and reset"); the menu shows "Changes pending" until then.

Keys
----

Two layouts, chosen on the Input page:

- **Einstein**: each PC key presses the Einstein key in the same place, and Shift gives what the Einstein prints above it (Shift+2 is `"`, the key right of P is `[ {`, shown as ← ¼). Use it with the Einstein's key chart, or for games.
- **PC**: each PC key types what is printed on it (Shift+2 is `@`, `=` is `=`, `'` is `'`). The core presses the Einstein key that has that character and sets or clears SHIFT for it. Every ASCII character is on its usual PC key.

In both:

| Einstein | PC |
|---|---|
| BREAK | Tab or Scroll Lock |
| GRAPH | Alt |
| CTRL | Ctrl |
| ALPHA LOCK | Caps Lock (the Caps Lock LED shows it) |
| ESC | Esc |
| DEL, INS | Backspace or Delete, Insert |
| Cursor keys | Arrow keys |
| F0 to F7 | F9 or F10, F1 to F7 |
| ½ ‖ key | F8 |
| ↑ ÷ key | = (Einstein layout) or keypad + |

The Einstein's font shows some ASCII characters as other symbols: `[` ←, `]` →, `{` ¼, `}` ¾, `\` ½, `|` ‖, `` ` `` £, `^` ↑, `~` ÷.

The 256's joysticks are read at ports 30h and 32h and through its pseudo ADC at 38h; the TC-01's analogue joystick ports read the MiSTer analogue sticks.

Changes in this version
-----------------------

The sound and picture faults reported on the forum and in issues #3, #5 and #7 came from how the core was clocked, not from the sound or video chips:

- One system clock with clock enables, from paulb-nl's clocks branch (issue #8): 21.375 MHz for the TC-01 and 21.477 MHz for the 256, set by reconfiguring the PLL when the model changes. The CPU and V9938 clocks used to be made from flip-flops that the timing analyser didn't know about, so each build of the core behaved differently.
- The V9938's CPU handshake is now in one clock domain (256 mode corruption).
- The PSG and FDC resets are registered instead of coming straight from the I/O decoder, so a glitch can no longer reset the sound chip mid-tune.
- The 256's VDP interrupt mask is on port 80h (it was on 27h), as the 256 MOS expects.
- The alpha lock latch is on port 22h, and the 256's ALPHA key and DIP switches are readable.
- The V9938 output is no longer scan-doubled twice, and it's sampled at its real dot clock (512-dot modes lost pixels).
- The TC-01 runs at 50 Hz PAL by default, as the UK machines with the TMS9129 did (it was 60 Hz NTSC).
- The drive select register works, with four drives.
- The CTC: writes on the right clock edge, a ZC/TO pulse on every count, RETI ends the service, and the interrupt line is a level (Lazy Jones's music).
- The serial port (8251) is connected to the MiSTer UART, its baud rate set by CTC channels 0 and 1 as on the board.
- The TC-01's PIO (printer and user port) answers as the chip does; nothing is attached to it.
- The 256's joystick ports (30h, 32h) and pseudo ADC (38h), and its 192 KB of video RAM (the V9938's expansion RAM), with the R#14 fix from the Geneve 9640 core's V9938.
- Two keyboard layouts; Esc is ESC (it was SPACE), and Insert, Delete and F10 are mapped.
- Load ROM 2 for the second ROM socket.
- The floppy controller: track 0 comes from the head position (the diagnostic's FDC test failed after a reset); status bit 7 is the WD1770's Motor On, which goes off after ten idle revolutions (Games Night, Card Sharp); on double-sided images the side is matched (Hyperball 1 and 2); and protected disks with several sectors of one ID get them in turn, as the disk rotates (Jump Mania).
- The `sys` framework is updated to the current Template_MiSTer.

Not implemented
---------------

- A printer: the PIO has nothing attached, so printing goes nowhere (BUSY reads not busy).
- The 256's cassette input and mouse (port 26h bits 7 and 6).
- Tatung Pipe expansion bus and the 80-column card.
- The floppy controller is four WD1793 replicas, one per drive, so each drive keeps its own track register; the real WD1770 has one.
- HQ2x on the 256.

Building and testing
--------------------

`tools/quartus-build.sh TAG` compiles the core with Quartus 17.0 on a build machine over ssh and copies the RBF back to `output_files/`.

`verilator/` holds a simulator of the core (CPU, both VDPs, PSG, FDC, keyboard). `make -C verilator`, then for example:

    verilator/obj_dir/Veinstein_sim --frames 150 --shots 149              # TC-01 boot screen to PNG
    verilator/obj_dir/Veinstein_sim --256 --disk game.dsk --type '{ctrl+break}@110' --frames 600 --wav out.wav

`tools/mkdsk.py` makes Einstein DSK images for it.

Thank you guys!
---------------

I want to thank Stan Hodge and Alan Steremberg for their help!
And I would also like to thank Fabrizio Di Vittorio for allowing me to include his diagnostic ROM with the core. You can enable it in OSD.

Thanks to paulb-nl for the clock rework, and to Flandango for tracking the sound and video faults down in 2024.

https://github.com/fdivitto/TatungEinsteinDiagnosticFirmware

Games, Software and information
-------------------------------

- http://www.tatungeinstein.co.uk/
- http://tatungeinstein.hopto.org/8-bit/Tatung%20Einstein/
