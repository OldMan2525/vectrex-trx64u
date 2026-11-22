# Vectrex (experimental)

GCE / Milton Bradley Vectrex for TRX64U-MultiCore, ported from [Vectrex_MiSTer](https://github.com/MiSTer-devel/Vectrex_MiSTer) (see `rtl/NOTICE`).
Early effort, not yet tested on a C64 Ultimate.

- Machine: MC6809 at 1.5 MHz, VIA 6522, AY-3-8912 (jt49), 1 KB RAM, Videodr0me's analog beam model (integrators, ZERO, RAMP, BLANK delays).
  Runs on the host's sys_clk with a 24 MHz clock enable that follows the System Mode (`rtl/trx/vectrex_nco.v`).
- Picture: `rtl/trx/vectrex_vfb.v` plots every 12 MHz beam sample into a 240 x 320 x 4 bit raster (block RAM). `vectrex_comp.v` makes the picture:
  upstream's 1080p raster at half size (424 x 540), the beam raster scaled 27/16 into it with phosphor decay, and the overlay; `vectrex_pixw.v` writes
  it to the DDR2 frame buffer (and reads the overlay's lines), shown 2 x (848 x 1080) centred on 1920 x 1080. No bloom, no dwell brightening.
- Overlays: upstream's `.art` files (Vectrex_MiSTer `overlays/overlays.zip`, or made with its `Overlay Tools`). Put `Game.art` beside `Game.vec`
  and it loads with the game; any `.art` can also be loaded from the Library ('Load overlay'); 'Overlay' On/Off in the settings. The app decodes the
  1080p plane, halves it (the most opaque of each 2 x 2) and turns its RGBA palette into the compositor's entries: clear = the beam as is, a filter
  tints the beam and shows a faint print, opaque artwork blocks the beam and shows the print. Normal orientation only (no Tate `_90CW`/`_90CCW`).
- ROMs: the 8 KB BIOS from the stick (`exec_rom.bin`, MAME `vectrex.zip`; also `vectrex.bin`, `system.img`). Without a cartridge the BIOS runs Mine Storm.
- Cartridges: `.vec`, `.bin`, `.gam` files up to 64 KB (PB6 bank switching for 64 KB images). No 256 KB flash carts, no EEPROM saves, no speech.
- Controls (player 1 = C64 joystick port 2, 'Swap joysticks' setting): stick = joystick or W A S D (digital, full deflection);
  buttons 1-4 = keys 1 2 3 4 (or Z X C V); fire and SPACE = button 4. Player 2: the other joystick, fire = button 4, F1 F3 F5 F7 = buttons 1-4.
- USB gamepads (the app's pad service, as for the SNES/NES cores): pad 1 = player 1, pad 2 = player 2, OR-ed with the above. Default map: D-pad/stick =
  stick, X/left = button 1, Y/top = 2, B/right = 3 (thrust in Mine Storm), A/bottom = 4 (fire); 'Map buttons, pad 1/2' on the Input tab remaps.

Unverified (first hardware run): picture orientation/mirroring (settings 'Flip vertical/horizontal'), stick polarity, brightness and decay, audio level.

Benches (iverilog, from this directory): `cd sim && iverilog -g2012 -o tb stub_vectrex.v tb_core.v ../rtl/trx/vectrex_*.v && vvp -n tb`
(the machine is a stub there: the VHDL is checked with `ghdl -a --std=08`). Standalone synthesis: `synth_check.tcl`.
