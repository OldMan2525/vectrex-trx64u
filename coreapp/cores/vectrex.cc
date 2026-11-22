// The Vectrex core's description for the generic application (blueprint). Written for this project; the machine is MiSTer-devel/Vectrex_MiSTer
// (cores/vectrex/rtl/NOTICE). Modelled on coreapp/cores/ti99.cc (ROMs through the aperture, read back) and nes.cc (a cartridge file that runs).
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "hk_defaults.h"
#include "ctx.h"
#include "boot.h"
#include "desc.h"
#include "fsif.h"
#include "cores.h"
#include "pad.h"
#include "vectrex_regs.h"

// ---- the aperture: one 8 KB slot (or less) through the BASIC block at offset 0, read back ----------------------------------------------------------
static int put_slot(CoreCtx *c, uint8_t hi, uint8_t slot, const uint8_t *p, uint32_t size, const char *role, char *msg, int msglen)
{
    static uint8_t back[VECTREX_SLOT_BYTES];
    c->io->wr(VECTREX_WBHI, hi);
    c->io->wr(VECTREX_WBADD, (uint8_t)(slot * 0x20));
    c->io->rom_write(0, p, size);
    c->io->rom_read(0, back, size);
    if (memcmp(back, p, size) != 0) {
        uint32_t first = 0, nd = 0;
        for (uint32_t i = 0; i < size; i++)
            if (back[i] != p[i]) { if (!nd) first = i; nd++; }
        snprintf(msg, msglen, "%s: read-back differs, %u of %u bytes, first at +%04X (got %02X want %02X)",
                 role, (unsigned)nd, (unsigned)size, (unsigned)(slot * VECTREX_SLOT_BYTES + first), back[first], p[first]);
        return 1;
    }
    return 0;
}

// ---- ROM: the 8 KB BIOS --------------------------------------------------------------------------------------------------------------------------
static int op_put_bios(CoreCtx *c, const OpArgs &a, OpOut &o)
{
    if (a.len(0) != VECTREX_BIOS_BYTES) {
        snprintf(o.msg, o.msglen, "BIOS: %u bytes, the machine takes %u", (unsigned)a.len(0), (unsigned)VECTREX_BIOS_BYTES);
        return OPE_FAILED;
    }
    return put_slot(c, VECTREX_HI_BIOS, 0, a.p(0), VECTREX_BIOS_BYTES, "BIOS", o.msg, o.msglen) ? OPE_FAILED : OPE_OK;
}
static const ArgSpec rom_arg[] = { ARG_BLOB("data") };
static const RomSpec roms[1] = {
    { "BIOS (Mine Storm)", { "exec_rom.bin", "vectrex.bin", "system.img", "bios.bin", 0 }, { VECTREX_BIOS_BYTES, 0 }, true, 0, "vectrex.put_bios" },
};

// ---- settings: the bits of CFG -------------------------------------------------------------------------------------------------------------------
static const char *const onoff_names[]   = { "Off", "On" };
static const char *const persist_names[] = { "Short", "Normal", "Long", "Very long" };
static const RegBind b_swap    = { VECTREX_CFG, 0, 1, 0 };
static const RegBind b_persist = { VECTREX_CFG, 1, 3, 0 };
static const RegBind b_flipv   = { VECTREX_CFG, 3, 1, 0 };
static const RegBind b_fliph   = { VECTREX_CFG, 4, 1, 0 };
static const char *const padmap_names[] = { "Default", "Custom" };
static const Setting settings[5] = {
    { "Swap joysticks",   onoff_names,   2, 0, WHEN_LIVE, 0, &b_swap },
    { "Phosphor decay",   persist_names, 4, 1, WHEN_LIVE, 0, &b_persist },
    { "Flip vertical",    onoff_names,   2, 0, WHEN_LIVE, 0, &b_flipv },
    { "Flip horizontal",  onoff_names,   2, 0, WHEN_LIVE, 0, &b_fliph },
    { "Pad map",          padmap_names,  2, 0, WHEN_LIVE, "pad.set_map" },
};

// T156: the USB pads. Register bit n = pad_names[n] (vectrex_regs.v PAD1 / PAD2); the controller's four buttons sit in a row, the default map puts
// them on the face buttons left to right as on the Vectrex pad: 1 = left (X), 2 = top (Y), 3 = right (B, thrust in Mine Storm), 4 = bottom (A, fire).
static const char *const pad_names[8] = { "Up", "Down", "Left", "Right", "Button 1", "Button 2", "Button 3", "Button 4" };
static const uint8_t pad_def[8] = { PAD_SRC_UP, PAD_SRC_DOWN, PAD_SRC_LEFT, PAD_SRC_RIGHT, PAD_D3_LEFT, PAD_D3_TOP, PAD_D3_RIGHT, PAD_D3_BOTTOM };
static const PadSpec pad_spec = { { VECTREX_PAD1, VECTREX_PAD2 }, 8, pad_names, pad_def };
static const char *const caps[] = { "pad" };

static const Task tasks[4] = {
    { "Reset", "machine.cold_reset", 0, 0, true },
    { "Reload ROMs, reset", "machine.reload_roms", 0, 0, true },
    { "Map buttons, pad 1", "menu.pad_map_1", 0, 0, false, 0, 0, false, 0, "input" },
    { "Map buttons, pad 2", "menu.pad_map_2", 0, 0, false, 0, 0, false, 0, "input" },
};

// ---- control -------------------------------------------------------------------------------------------------------------------------------------
static int vectrex_init(CoreCtx *c, char *, int)
{
    c->io->wr(VECTREX_CTRL, VECTREX_CTRL_RESET);
    c->io->mode_reset(true);
    return 0;
}
static int vectrex_release(CoreCtx *c, char *, int)
{
    c->io->wr(VECTREX_CTRL, 0);
    c->io->mode_reset(false);
    return 0;
}

// ---- cartridge: a raw image (.vec / .bin / .gam) of up to 64 KB into the cartridge RAM, 8 KB a slot, while CTRL b2 is set -------------------------
static int vectrex_run(CoreCtx *c, const char *path, char *msg, int msglen)
{
    static uint8_t chunk[VECTREX_SLOT_BYTES];
    CoreFile *f = c->fs->open(path, false);
    if (!f) {
        snprintf(msg, msglen, "cannot open %s", path);
        return 1;
    }
    uint32_t size = fs_size32(f->size());
    if (size == 0 || size > VECTREX_CART_MAX) {
        c->fs->close(f);
        snprintf(msg, msglen, "%u bytes: a Vectrex cartridge here is 1 byte .. 64 KB", (unsigned)size);
        return 1;
    }
    vectrex_init(c, msg, msglen);                          // hold: from here on the old cartridge is gone
    c->program_loaded = false;
    c->io->delay_ms(2);
    c->io->wr(VECTREX_CTRL, VECTREX_CTRL_RESET | VECTREX_CTRL_LOAD);   // the rising edge forgets the old image
    c->io->delay_ms(1);
    int bad = 0;
    for (uint32_t o = 0; o < size && !bad; o += VECTREX_SLOT_BYTES) {
        uint32_t n = size - o < VECTREX_SLOT_BYTES ? size - o : VECTREX_SLOT_BYTES;
        if (!f->read(o, chunk, n)) {
            snprintf(msg, msglen, "cannot read %s (the medium is gone?). The machine stays held.", path);
            bad = 1;
            break;
        }
        bad = put_slot(c, VECTREX_HI_CART, (uint8_t)(o / VECTREX_SLOT_BYTES), chunk, n, "cartridge", msg, msglen);
    }
    c->fs->close(f);
    c->io->wr(VECTREX_CTRL, VECTREX_CTRL_RESET);           // load off: the core keeps the image and its size
    if (bad) {
        return 1;
    }
    c->program_loaded = true;
    printf("[vectrex] %s: %u bytes\n", path, (unsigned)size);
    return boot_finish(c, msg, msglen);
}
static int op_run(CoreCtx *c, const OpArgs &a, OpOut &o) { return vectrex_run(c, a.s(0), o.msg, o.msglen) ? OPE_FAILED : OPE_OK; }
static const ArgSpec run_args[] = { ARG_PATH("path") };
static const OpBind run_bind[] = { B_FILE("path") };
static const FileAction cart_actions[] = { { "Run", "vectrex.run", run_bind, 1, true } };
static const FileType filetypes[] = { { ".vec", cart_actions, 1 }, { ".gam", cart_actions, 1 }, { ".bin", cart_actions, 1 } };

static void vectrex_register(OpRegistry &r)
{
    r.contributor("vectrex");
    r.add_op("vectrex.put_bios", rom_arg, 1, op_put_bios);
    r.add_op("vectrex.run", run_args, 1, op_run);
}

// T162 D3: the state block of the bug report. Side-effect-free reads only.
static const ReportReg report_regs[] = {
    { "CTRL (b0 reset, b1 halt, b2 load)", 0x0A0, 1 }, { "CFG", 0x0A1, 1 }, { "STATUS (b0 in reset, b1 held, b2 load)", 0x0A4, 1 },
    { "FRAMES", 0x0A8, 2 }, { "FB_LATEST", 0x0C0, 1 }, { "FRAME_SEQ", 0x0C1, 1 }, { "FB_OVERRUNS", 0x0C2, 2 }, { "Beam samples drawn", 0x0B0, 2 },
};

extern const CoreDesc vectrex_desc;
const CoreDesc vectrex_desc = {
    { 'V', 'E', 'C', 'X' },
    "Vectrex",
    "Vectrex",
    "Vectrex",
    "vectrex",
    "Vectrex Settings",
    1,
    roms, 1,
    settings, 5,
    tasks, 4,
    filetypes, 3,
    0, 0,                                      // media slots
    // 240 x 320 (portrait 3:4) shown 3 x 3 = 720 x 960, centred on 1920 x 1080; the buffers are the core's reset values of FB_BASE / FB_STRIDE
    { 240, 320, 3, 600, 60, VECTREX_FB_ADDR, VECTREX_FB_STRIDE_BYTES, 4, VECTREX_FB_LATEST, VECTREX_FRAME_SEQ, VECTREX_FB_BASE, VECTREX_FB_STRIDE },
    { VECTREX_STATUS, VECTREX_ST_HELD, 200 },
    vectrex_init, vectrex_release, 0, 20,
    "pad.poll", 16, false,                     // the USB pads (T156)
    0, 0,                                      // the BIOS boots by itself (Mine Storm without a cartridge)
    vectrex_register,
    caps, 1,                                   // capabilities: the USB pads
    false, false, 0, 0, 0, 0, 0, 0, 0,
    0,                                         // type script
    0,                                         // run
    0,                                         // memory size
    0, 0, 0, 0,                                // cold_start, id_feat_reg, id_feat_mask, id_feat_val
    0, 0,                                      // menu_rec, menu_rec_n
    0,                                         // core_id
    report_regs, (int)(sizeof(report_regs) / sizeof(report_regs[0])),
    0, false, &pad_spec, 0, false,             // rawkeys, own_volume, pad, live_ms, menu_first
    0, 0,                                      // media flush / pending
    0,                                         // mount slots
    &hk_console,                               // the default hotkey map of the consoles (hk_defaults.h)
    0, false, 0,                               // alt_video, no_tone, rom_key
    0,                                         // machine_info
};
