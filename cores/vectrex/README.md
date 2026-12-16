# Vectrex (experimental)

GCE / Milton Bradley Vectrex for TRX64U-MultiCore, ported from [Vectrex_MiSTer](https://github.com/MiSTer-devel/Vectrex_MiSTer) (see `rtl/NOTICE`).
Tested on a C64 Ultimate with host 0.3.3 (see the root README for versions).

- Machine: MC6809 at 1.5 MHz, VIA 6522, AY-3-8912 (jt49), 1 KB RAM, Videodr0me's analog beam model (integrators, ZERO, RAMP, BLANK delays).
  Runs on the host's sys_clk with a 24 MHz clock enable that follows the System Mode (`rtl/trx/vectrex_nco.v`).
- Picture: `rtl/trx/vectrex_vfb.v` plots every 12 MHz beam sample into a 240 x 320 x 4 bit raster (block RAM). `vectrex_comp.v` makes the picture:
  upstream's 1080p raster at half size (424 x 540), the beam raster scaled 27/16 into it with phosphor decay, and the overlay; `vectrex_pixw.v` writes
  it to the DDR2 frame buffer (and reads the overlay's lines), shown 2 x (848 x 1080) centred on 1920 x 1080.
- Smooth vectors ('Vectors: Smooth', live): `vectrex_strokes.v` turns the beam into strokes (a stroke ends where the integrators' per-sample step
  changes: corners, blanking, a beam that stops), three lists of 1024 that turn at the BIOS's 50 Hz Timer 2 frame; `vectrex_smooth.v` (on the DDR2's
  75 MHz clock) draws the newest list and, dimmed by 'Phosphor decay', the one before it into an 848 x 1080 picture shown 1:1 (all 1080 lines):
  anti-aliased lines with a Gaussian beam profile, dots as spots that grow with the dwell, the overlay at full size. A frame takes about 6-8 ms
  of the 20 ms (bench). `vectrex_glow.v` adds the bloom and the halo around the smooth picture. The core is a large core (cores/vectrex/mono) for the room.
- Overlays: upstream's `.art` files (Vectrex_MiSTer `overlays/overlays.zip`, or made with its `Overlay Tools`). Put `Game.art` beside `Game.vec`
  and it loads with the game; any `.art` can also be loaded from the Library ('Load overlay'); 'Overlay' On/Off in the settings. The app decodes the
  1080p plane, halves it (the most opaque of each 2 x 2) and turns its RGBA palette into the compositor's entries: clear = the beam as is, a filter
  tints the beam and shows a faint print, opaque artwork blocks the beam and shows the print. Normal orientation only (no Tate `_90CW`/`_90CCW`).
- ROMs: the 8 KB BIOS from the core's roms folder on the stick (`exec_rom.bin`, MAME `vectrex.zip`; also `vectrex.bin`, `system.img`, `bios.bin`). Without a cartridge the BIOS runs Mine Storm;
  its overlay is loaded automatically at a start: `<BIOS file stem>.art` (e.g. `exec_rom.art`), else the first `.art` in the roms folder whose name starts with `minestorm` (any case; spaces, `_` and `-` ignored).
- Cartridges: `.vec`, `.bin`, `.gam` files up to 64 KB (PB6 bank switching for 64 KB images). No 256 KB flash carts, no EEPROM saves, no speech.
- Controls (player 1 = C64 joystick port 2, 'Swap joysticks' setting): stick = joystick or W A S D (digital, full deflection);
  buttons 1-4 = keys 1 2 3 4 (or Z X C V); fire and SPACE = button 4. Player 2: the other joystick, fire = button 4, F1 F3 F5 F7 = buttons 1-4.
- USB gamepads (the app's pad service, as for the SNES/NES cores): pad 1 = player 1, pad 2 = player 2, OR-ed with the above. Default map: D-pad/stick =
  stick, X/left = button 1, Y/top = 2, B/right = 3 (thrust in Mine Storm), A/bottom = 4 (fire); 'Map buttons, pad 1/2' on the Input tab remaps.
- 'Video system' (NTSC 60 Hz default, PAL 50 Hz), as the SNES core: the host's 50 / 60 Hz picture family (HDMI timing and the analogue port's rate). The game itself runs at 50 Hz (BIOS timer); at 60 Hz the picture repeats frames.
- Analogue (A/V port): with the host's 'Analog' item on RGB / S-Video (or From Host with one of them) HDMI is black while a game runs (no DDR2 reads for it, so the 15 kHz picture is not disturbed); the menus stay on HDMI.
  'Analog shape': Side bars (default; the portrait picture in its own shape, centred) or Stretched (over the whole width). PAL 50 on an NTSC-timed analogue monitor can clip top and bottom.

TODO(user): brightness, decay and audio level settings are not yet documented here beyond the on-screen settings names.

Benches (iverilog, from this directory): `cd sim && iverilog -g2012 -o tb stub_vectrex.v tb_core.v ../rtl/trx/vectrex_*.v && vvp -n tb`
(the machine is a stub there: the VHDL is checked with `ghdl -a --std=08`). Standalone synthesis: `synth_check.tcl`.
