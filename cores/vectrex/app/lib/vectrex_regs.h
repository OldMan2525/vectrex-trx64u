// The Vectrex core's register block as the application uses it. Source: cores/vectrex/rtl/trx/vectrex_regs.v (same common registers as the VC-20 core's).
// The registers are named by the driver table of the app (drvtab.h, made from the TOML A: cores/vectrex/app/gateware.toml and the blocks of the base that sdk.toml names); the offset the core's
// register interface (RegBind, CoreIo rd/wr) takes is the address in the table minus the address of the block "ident", which sits at the start of the core's window.
#ifndef COREAPP_VECTREX_REGS_H
#define COREAPP_VECTREX_REGS_H

#include "drvtab.h"
#define VECTREX_OFS(addr)   ((addr) - DRV_ident_ADDR)

#define VECTREX_ID0        VECTREX_OFS(DRV_ident_id_ADDR)            // "VECX"
#define VECTREX_CTRL       VECTREX_OFS(DRV_vx_machine_ctrl_ADDR)     // b0 reset hold, b1 halt, b2 cartridge load
#define VECTREX_CTRL_RESET DRV_vx_machine_ctrl_reset_hold_MASK
#define VECTREX_CTRL_LOAD  DRV_vx_machine_ctrl_load_MASK
#define VECTREX_CFG        VECTREX_OFS(DRV_vx_machine_cfg_ADDR)      // b0 swap joysticks, b2:1 persistence (reset value 0x02), b3 flip vertical, b4 flip horizontal
#define VECTREX_WBADD      VECTREX_OFS(DRV_vx_machine_wbadd_ADDR)    // added to bits 15:8 of the bus address (8 KB slot n = n * 0x20)
#define VECTREX_WBHI       VECTREX_OFS(DRV_vx_machine_wbhi_ADDR)     // upper byte of the bus address behind the ROM aperture
#define VECTREX_OVCTL      VECTREX_OFS(DRV_vx_machine_ovctl_ADDR)    // b0 the overlay is shown (vectrex_comp.v)
#define VECTREX_VXMODE     VECTREX_OFS(DRV_vx_machine_vxmode_ADDR)   // b0 smooth vectors (vectrex_smooth.v: the 848 x 1080 picture), b3:2 bloom, b5:4 halo
#define VECTREX_STATUS     VECTREX_OFS(DRV_vx_machine_status_ADDR)   // b0 the machine is in reset, b1 held (Freeze), b2 cartridge load
#define VECTREX_ST_HELD    DRV_vx_machine_status_held_MASK
#define VECTREX_FRAMES     VECTREX_OFS(DRV_vx_machine_frames_ADDR)
#define VECTREX_PAD1       VECTREX_OFS(DRV_vx_pads_pad1_ADDR)        // 16 bit, low byte first: the USB pad of player 1 (T156): b0 up, b1 down, b2 left, b3 right, b4..b7 buttons 1..4
#define VECTREX_PAD2       VECTREX_OFS(DRV_vx_pads_pad2_ADDR)
#define VECTREX_FB_LATEST  VECTREX_OFS(DRV_vx_video_fb_latest_ADDR)  // b7 valid, b1:0 the buffer of the newest complete frame
#define VECTREX_FRAME_SEQ  VECTREX_OFS(DRV_vx_video_frame_seq_ADDR)
#define VECTREX_FB_OVERRUNS VECTREX_OFS(DRV_vx_video_fb_overruns_ADDR)
#define VECTREX_FB_BASE    VECTREX_OFS(DRV_vx_video_fb_base_ADDR)    // 32 bit, DDR2 byte address of buffer 0 (reset value 0x01D00000)
#define VECTREX_FB_STRIDE  VECTREX_OFS(DRV_vx_video_fb_stride_ADDR)  // 32 bit (reset value 0x00100000)
#define VECTREX_BEAM       VECTREX_OFS(DRV_vx_diag_beam_ADDR)        // beam samples drawn (diagnostics)

// PX_AVOPT: the host pixel layer's register 0x0AC of page 6 (0x60AC in the core window), write only, 32 bit little endian (byte 3 commits; the host's PX_* registers
// are written the same way). Not in the TOML A: the host's layer owns page 6. Only the Vectrex copy of the host (cores/vectrex/mono/host, gen_mono.py) has it.
//   b0 HDMI black while the analogue port is on (Analog RGB / S-Video) and the shown picture is portrait (W < H: the game; the menu is landscape and stays on HDMI)
//   b1 side bars: the portrait picture takes 848 of the 1440 clocks of the analogue line, centred, black outside (0 = stretched over the whole window)
#define VECTREX_PX_AVOPT   0x60ACu
#define VECTREX_AVOPT_HDMI_BLACK 0x01u
#define VECTREX_AVOPT_SIDEBARS   0x02u

// the picture: four buffers of 424 x 540 RGB565 (vectrex_pixw) at the core's reset values of FB_BASE / FB_STRIDE
#define VECTREX_FB_ADDR    0x01D00000u
#define VECTREX_FB_STRIDE_BYTES 0x00100000u

// the smooth picture: four buffers of 848 x 1080 RGB565 (vectrex_smooth.v) at the core's reset values of FB2_BASE / FB2_STRIDE
#define VECTREX_FB2_LATEST VECTREX_OFS(DRV_vx_video2_fb2_latest_ADDR)
#define VECTREX_FRAME2_SEQ VECTREX_OFS(DRV_vx_video2_frame2_seq_ADDR)
#define VECTREX_FB2_TIME   VECTREX_OFS(DRV_vx_video2_fb2_time_ADDR)  // 16 bit: the last frame's render time in units of 1024 DDR2 clocks (13.7 us)
#define VECTREX_FB2_BASE   VECTREX_OFS(DRV_vx_video2_fb2_base_ADDR)
#define VECTREX_FB2_STRIDE VECTREX_OFS(DRV_vx_video2_fb2_stride_ADDR)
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
