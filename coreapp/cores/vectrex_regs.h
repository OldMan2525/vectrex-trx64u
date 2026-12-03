// The Vectrex core's register block as the application uses it. Source: cores/vectrex/rtl/trx/vectrex_regs.v (same common registers as the VC-20 core's).
#ifndef COREAPP_VECTREX_REGS_H
#define COREAPP_VECTREX_REGS_H

#define VECTREX_ID0        0x000          // "VECX"
#define VECTREX_CTRL       0x0A0          // b0 reset hold, b1 halt, b2 cartridge load
#define VECTREX_CTRL_RESET 0x01
#define VECTREX_CTRL_LOAD  0x04
#define VECTREX_CFG        0x0A1          // b0 swap joysticks, b2:1 persistence (reset value 0x02), b3 flip vertical, b4 flip horizontal
#define VECTREX_WBADD      0x0A2          // added to bits 15:8 of the bus address (8 KB slot n = n * 0x20)
#define VECTREX_WBHI       0x0A3          // upper byte of the bus address behind the ROM aperture
#define VECTREX_OVCTL      0x0A5          // b0 the overlay is shown (vectrex_comp.v)
#define VECTREX_VXMODE     0x0A6          // b0 smooth vectors (vectrex_smooth.v: the 848 x 1080 picture)
#define VECTREX_STATUS     0x0A4          // b0 the machine is in reset, b1 held (Freeze), b2 cartridge load
#define VECTREX_ST_HELD    0x02
#define VECTREX_PAD1       0x0F4          // 16 bit, low byte first: the USB pad of player 1 (T156): b0 up, b1 down, b2 left, b3 right, b4..b7 buttons 1..4
#define VECTREX_PAD2       0x0F6
#define VECTREX_FB_LATEST  0x0C0          // b7 valid, b1:0 the buffer of the newest complete frame
#define VECTREX_FRAME_SEQ  0x0C1
#define VECTREX_FB_BASE    0x0C4          // 32 bit, DDR2 byte address of buffer 0 (reset value 0x01D00000)
#define VECTREX_FB_STRIDE  0x0C8          // 32 bit (reset value 0x00100000)

// the picture: four buffers of 424 x 540 RGB565 (vectrex_pixw) at the core's reset values of FB_BASE / FB_STRIDE
#define VECTREX_FB_ADDR    0x01D00000u
#define VECTREX_FB_STRIDE_BYTES 0x00100000u

// the smooth picture: four buffers of 848 x 1080 RGB565 (vectrex_smooth.v) at the core's reset values of FB2_BASE / FB2_STRIDE
#define VECTREX_FB2_LATEST 0x0D0
#define VECTREX_FRAME2_SEQ 0x0D1
#define VECTREX_FB2_TIME   0x0D2          // 16 bit: the last frame's render time in units of 1024 DDR2 clocks (13.7 us)
#define VECTREX_FB2_BASE   0x0D4
#define VECTREX_FB2_STRIDE 0x0D8
#define VECTREX_FB2_ADDR   0x01400000u
#define VECTREX_FB2_STRIDE_BYTES 0x00200000u

// the ROM aperture (8 KB through the BASIC block at offset 0): VECTREX_WBHI selects the memory, VECTREX_WBADD = slot * 0x20 the 8 KB slot
#define VECTREX_HI_BIOS    0x01u          // the BIOS RAM, 8 KB
#define VECTREX_HI_CART    0x02u          // the cartridge RAM, 64 KB (eight slots), written only while CTRL b2 is set
#define VECTREX_HI_PAL     0x03u          // the overlay palette, 1 KB: entry * 4 + {base lo, base hi, gain lo, gain hi} (vectrex_comp.v)

#define VECTREX_BIOS_BYTES 8192u
#define VECTREX_CART_MAX   65536u
#define VECTREX_SLOT_BYTES 8192u

#endif
