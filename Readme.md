Tatung Einstein for MiSTer FPGA
===============================

This is the port of the Tatung Einstein TC-01 & 256 for MiSTer FPGA by Pierco (Pierre Cornier).

Insert a DSK file in drive 0 and press CTRL+BREAK (CTRL+TAB or CTRL+Scroll Lock) to load it. Use the `DIR` command to list the files if it's not a bootable disk. If you want to run a COM file, just type the name without the extension and press the [ENTER] key. For XBS basic files, you will need to load the XBasic first (insert the disk and type `XBAS`), then load your XBS file with `LOAD "filename"` and type `RUN`.

Disks are Extended DSK images (40 tracks, 10 sectors of 512 bytes per side, as made by most Einstein tools and archives).

Menu
----

| Page | Option | Notes |
|---|---|---|
| (top) | Pri. disk 0, Disk 1 | Two drives; drive 1 is the second internal drive. |
| (top) | Load ROM | Replaces the MOS ROM (8 or 16 KB) until the core is reloaded. Name it `boot0.rom` (or `boot.rom`) in `games/TatungEinstein` to load it at start-up. |
| Machine | Model | TC-01 or Einstein 256. |
| Machine | Language | 256 only: the DIP switches the MOS reads (English, ASCII, German, Spanish). |
| Video | Video standard | PAL (50 Hz, the UK machines) or NTSC (60 Hz). On the 256 it is also the DIP switch the MOS reads. |
| Video | Border | TC-01 only: show the overscan border. |
| Video | Aspect ratio, Scale, Scandoubler Fx | Standard MiSTer video options. HQ2x is TC-01 only. |
| Input | Joystick, Swap Alt/Win keys | |
| Advanced | Diagnostic ROM | TC-01 only. |

Changes to the model, the DIP switches and the diagnostic ROM are applied at the next reset ("Apply and reset"); the menu shows "Changes pending" until then.

Keys
----

| Einstein | PC |
|---|---|
| BREAK | Tab or Scroll Lock |
| GRAPH | Alt |
| ALPHA LOCK | Caps Lock (the Caps Lock LED shows it) |
| F0 to F7 | F9, F1 to F7 |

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
- The drive select register works, with two drives.
- The `sys` framework is updated to the current Template_MiSTer.

Not implemented
---------------

- Serial port (8251, port 10h).
- PIO / printer port and user port (Z80 PIO, port 30h); the 256's second joystick and its cassette input.
- Tatung Pipe expansion bus, 80-column card, drives 2 and 3.
- The diagnostic ROM fails at the floppy disc controller test.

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
