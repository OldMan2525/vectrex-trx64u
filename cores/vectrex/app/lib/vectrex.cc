// The Vectrex core's application: its descriptor and hooks (cores/vectrex/app, own SDK app since host 0.3.0). Written for this project; the machine is MiSTer-devel/Vectrex_MiSTer
// (cores/vectrex/rtl/NOTICE). Modelled on coreapp/cores/ti99.cc (ROMs through the aperture, read back) and nes.cc (a cartridge file that runs).
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <strings.h>
#include <ctype.h>

// ---- overlays: Vectrex_MiSTer's .art files (VART v1, written by its "Overlay Tools/vart_encoder.py") ------------------------------------------------
// A container: a 64-byte header ("VART", version 1, layer and plane counts, total size, CRC, descriptor offset 64 / size 48), one 48-byte descriptor
// per plane (width, height, layer, role, index bits 4/6/8, flags, palette entries, palette and payload offsets and sizes, ...), a palette of
// 2^bits RGBA entries per plane and the plane's rows: each row a record (u16 bit count, the bits LSB first, padded to 8 bytes) of packets:
// header byte 0nnnnnnn = n+1 literal indices, 10nnnnnn = one index repeated n+1 times, 11nnnnnn = n+1 indices copied from the row above.
// We use the 1080p plane (1360 x 1080; Normal artwork 846 x 1080 at x 257) twice: at half size, 424 x 540 indices for the standard picture
// (vectrex_comp.v), each the most opaque of its 2 x 2 source pixels (so thin opaque lines and lettering survive), and at full size, 848 x 1080
// (source x 257 .. 1104) for the smooth picture (vectrex_smooth.v); the palette becomes the compositors' {base, gain} entries. Rotated (Tate, _90CW / _90CCW) artwork is not supported: the core shows the Normal orientation only.
#define ART_W        1360
#define ART_H        1080
#define ART_X0       257
#define OV_W         424
#define OV_H         540
#define OV_STRIDE    512u
#define OV_LINE_BYTES 432u                       // 27 words: what the core reads of a line
#define OVF_W        848                         // the full-size plane (vectrex_smooth.v): 848 indices, 1024 bytes a line
#define OVF_STRIDE   1024u

struct ArtReader {                               // sequential reads from the file (the decoder never seeks backwards inside the payload)
    bool (*read)(void *ctx, uint32_t off, void *buf, uint32_t n);
    void *ctx;
    uint32_t size;
};

static uint32_t rd_le(const uint8_t *p, int n) { uint32_t v = 0; for (int i = n - 1; i >= 0; i--) v = (v << 8) | p[i]; return v; }

// the payload as a stream of bytes, 4 KB at a time
struct ArtStream {
    const ArtReader *r; uint32_t pos, end; uint8_t buf[4096]; uint32_t bpos, blen;
    bool fill() {
        uint32_t n = end - pos < sizeof(buf) ? end - pos : (uint32_t)sizeof(buf);
        if (n == 0 || !r->read(r->ctx, pos, buf, n)) return false;
        pos += n; bpos = 0; blen = n; return true;
    }
    bool get(uint8_t *out, uint32_t n) {
        while (n) {
            if (bpos == blen && !fill()) return false;
            uint32_t k = blen - bpos < n ? blen - bpos : n;
            memcpy(out, buf + bpos, k); out += k; bpos += k; n -= k;
        }
        return true;
    }
};

// one row record into idx[ART_W]; prev is the row above (null for the first row)
static bool art_row(ArtStream &st, int bits, const uint8_t *prev, uint8_t *idx)
{
    static uint8_t rec[2048];
    uint8_t h2[2];
    if (!st.get(h2, 2)) return false;
    uint32_t nbits = rd_le(h2, 2);
    uint32_t nbytes = (nbits + 7) / 8;
    uint32_t total = (2 + nbytes + 7) & ~7u;
    if (total - 2 > sizeof(rec) || !st.get(rec, total - 2)) return false;
    uint32_t bp = 0;
    auto take = [&](int w, uint32_t *v) -> bool {
        if (bp + (uint32_t)w > nbits) return false;
        uint32_t x = 0;
        for (int i = 0; i < w; i++, bp++) x |= (uint32_t)((rec[bp >> 3] >> (bp & 7)) & 1) << i;
        *v = x; return true;
    };
    int x = 0;
    while (x < ART_W) {
        uint32_t hd, v;
        if (!take(8, &hd)) return false;
        int n;
        if (!(hd & 0x80)) {
            n = (int)(hd & 0x7F) + 1;
            if (x + n > ART_W) return false;
            for (int i = 0; i < n; i++) { if (!take(bits, &v)) return false; idx[x++] = (uint8_t)v; }
        } else if (!(hd & 0x40)) {
            n = (int)(hd & 0x3F) + 1;
            if (x + n > ART_W || !take(bits, &v)) return false;
            memset(idx + x, (int)v, (size_t)n); x += n;
        } else {
            n = (int)(hd & 0x3F) + 1;
            if (!prev || x + n > ART_W) return false;
            memcpy(idx + x, prev + x, (size_t)n); x += n;
        }
    }
    return bp == nbits;
}

// The compositor's palette entry from an RGBA overlay colour (vectrex_comp.v: out = base + gain * G(I) / 32, RGB565 fields).
//   clear (alpha 0): no base, the phosphor colour as gain (the beam as without an overlay)
//   opaque (alpha >= 250): the print lit by the room (55 % of its colour), no gain: the beam is blocked
//   a filter (in between, 51 = upstream's standard): the beam passes in the filter's hue (gain = phosphor x hue, by strength t = alpha / 51,
//   at most 1), and the print shows faintly (base = colour x alpha / 255 x 60 %)
#define PH_R 29
#define PH_G 61
#define PH_B 31
static void art_entry(uint8_t r, uint8_t g, uint8_t b, uint8_t a, uint8_t out[4])
{
    uint32_t br, bg, bb, gr, gg, gb;
    if (a == 0) {
        br = bg = bb = 0; gr = PH_R; gg = PH_G; gb = PH_B;
    } else if (a >= 250) {
        br = (uint32_t)r * 55 / 100 >> 3; bg = (uint32_t)g * 55 / 100 >> 2; bb = (uint32_t)b * 55 / 100 >> 3; gr = gg = gb = 0;
    } else {
        uint32_t t = a >= 51 ? 256 : (uint32_t)a * 256 / 51;              // filter strength, 256 = full
        uint32_t m = r > g ? r : g; if (b > m) m = b; if (m == 0) m = 1;
        uint32_t hr = (uint32_t)r * 256 / m, hg = (uint32_t)g * 256 / m, hb = (uint32_t)b * 256 / m;   // the hue, 256 = full
        gr = (PH_R * (256 - t) + PH_R * hr / 256 * t) / 256;
        gg = (PH_G * (256 - t) + PH_G * hg / 256 * t) / 256;
        gb = (PH_B * (256 - t) + PH_B * hb / 256 * t) / 256;
        br = (uint32_t)r * a / 255 * 60 / 100 >> 3; bg = (uint32_t)g * a / 255 * 60 / 100 >> 2; bb = (uint32_t)b * a / 255 * 60 / 100 >> 3;
    }
    uint16_t base = (uint16_t)((br << 11) | (bg << 5) | bb), gain = (uint16_t)((gr << 11) | (gg << 5) | gb);
    out[0] = (uint8_t)base; out[1] = (uint8_t)(base >> 8); out[2] = (uint8_t)gain; out[3] = (uint8_t)(gain >> 8);
}
static const uint8_t art_phosphor_entry[4] = { 0x00, 0x00, 0xBF, 0xEF };   // base 0, gain 0xEFBF (R 29, G 61, B 31): entry 0 without an overlay

// Decodes the 1080p plane: `line(ctx, y, idx, row_a, row_b)` gets the 424 + 8 indices of half-size line y (0..539) in order, and the 848
// full-size indices of rows 2y and 2y + 1; pal gets 256 compositor entries.
// 0 = done; otherwise msg says why.
static int art_decode(const ArtReader &r, void (*line)(void *ctx, int y, const uint8_t *idx, const uint8_t *row_a, const uint8_t *row_b), void *lctx,
                      uint8_t pal[1024], char *msg, int msglen)
{
    static uint8_t hdr[64], d[48], rowa[ART_W], rowb[ART_W], out[OV_LINE_BYTES], rgba[1024];
    static ArtStream st;
    if (r.size < 64 || !r.read(r.ctx, 0, hdr, 64) || memcmp(hdr, "VART", 4) != 0 || hdr[4] != 1) {
        snprintf(msg, msglen, "not a VART v1 overlay (.art) file"); return 1;
    }
    uint32_t nplanes = hdr[7], total = rd_le(hdr + 8, 4), doff = rd_le(hdr + 16, 4), dsize = rd_le(hdr + 20, 2);
    if (total != r.size || doff != 64 || dsize != 48 || nplanes == 0) {
        snprintf(msg, msglen, "the .art header does not fit the file (size %u, header says %u)", (unsigned)r.size, (unsigned)total); return 1;
    }
    int bits = 0; uint32_t poff = 0, psize = 0, aoff = 0, asize = 0, npal = 0;
    for (uint32_t i = 0; i < nplanes; i++) {
        if (!r.read(r.ctx, doff + i * 48, d, 48)) { snprintf(msg, msglen, "cannot read the .art descriptors"); return 1; }
        if (rd_le(d, 2) == ART_W && rd_le(d + 2, 2) == ART_H && d[5] == 0) {
            bits = d[6]; npal = rd_le(d + 8, 2); poff = rd_le(d + 12, 4); psize = rd_le(d + 16, 4); aoff = rd_le(d + 20, 4); asize = rd_le(d + 24, 4);
            break;
        }
    }
    if (!bits) { snprintf(msg, msglen, "the .art file has no 1360 x 1080 overlay plane"); return 1; }
    if ((bits != 4 && bits != 6 && bits != 8) || npal != (1u << bits) || psize != npal * 4 || poff + psize > r.size || aoff + asize > r.size) {
        snprintf(msg, msglen, "the .art 1080p plane is malformed"); return 1;
    }
    if (!r.read(r.ctx, poff, rgba, psize)) { snprintf(msg, msglen, "cannot read the .art palette"); return 1; }
    for (uint32_t k = 0; k < 256; k++) {
        if (k < npal) art_entry(rgba[4 * k], rgba[4 * k + 1], rgba[4 * k + 2], rgba[4 * k + 3], pal + 4 * k);
        else memcpy(pal + 4 * k, art_phosphor_entry, 4);
    }
    st.r = &r; st.pos = aoff; st.end = aoff + asize; st.bpos = st.blen = 0;
    const uint8_t *prev = 0;
    for (int y = 0; y < OV_H; y++) {
        if (!art_row(st, bits, prev, rowa) || !art_row(st, bits, rowa, rowb)) {
            snprintf(msg, msglen, "the .art 1080p plane is damaged at row %d", 2 * y); return 1;
        }
        prev = rowb;                             // the next pair's first row copies from this pair's second row (different buffers)
        for (int x = 0; x < OV_W; x++) {
            int sx = ART_X0 + 2 * x;
            uint8_t c4[4] = { rowa[sx], rowa[sx + 1], rowb[sx], rowb[sx + 1] };
            uint8_t best = c4[0];
            for (int k = 1; k < 4; k++) if (rgba[4 * c4[k] + 3] > rgba[4 * best + 3]) best = c4[k];
            out[x] = best;
        }
        memset(out + OV_W, out[OV_W - 1], OV_LINE_BYTES - OV_W);
        line(lctx, y, out, rowa + ART_X0, rowb + ART_X0);
    }
    return 0;
}

#ifndef VECTREX_ART_TEST
#include "hk_defaults.h"
#include "ctx.h"
#include "boot.h"
#include "desc.h"
#include "fsif.h"
#include "romfind.h"
#include "cores.h"
#include "pad.h"
#include "video.h"
#include "picture.h"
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
static const char *const vectors_names[] = { "Standard", "Smooth" };
static const char *const glow_names[] = { "Off", "Low", "High", "Max" };   // smooth vectors only (vectrex_glow.v)
// "Video system": as the SNES (cores/snes/app/lib/snes.cc): PAL (50 Hz) or NTSC (60 Hz) through picture_set_system only. The host starts a large core at PAL 50 Hz, so without it the
// Picture list offers 50 Hz rows only and the A/V port runs PAL and cuts the menu's top and bottom. No C64_VIDEOFORMAT write: that would move sys_clk (mode_ctl) and with it the
// HDMI synthesizer's reference, i.e. the HDMI pixel clock (NTSC 153.8 MHz instead of 148.1, PAL-60 154.8). The core's own clock does not depend on it (the game runs at 50 Hz,
// BIOS Timer 2; at 60 Hz the picture repeats frames). Default NTSC, as the acorn26 core. PAL-60 is gone: with sys_clk fixed it would be NTSC's 60 Hz row again.
static const char *const vsys_names[] = { "NTSC (60 Hz)", "PAL (50 Hz)" };
// "Analog shape" (the analogue picture only): Side bars = the picture in its own shape (848 of the 1440 clocks of the line, centred, black bars), Stretched = over the whole line
static const char *const shape_names[] = { "Side bars", "Stretched" };
static const Setting settings[11] = {
    { "Video system",     vsys_names,    2, 0, WHEN_LIVE, "vectrex.set_system" },
    { "Swap joysticks",   onoff_names,   2, 0, WHEN_LIVE, 0, &b_swap },
    { "Phosphor decay",   persist_names, 4, 1, WHEN_LIVE, 0, &b_persist },
    { "Flip vertical",    onoff_names,   2, 0, WHEN_LIVE, 0, &b_flipv },
    { "Flip horizontal",  onoff_names,   2, 0, WHEN_LIVE, 0, &b_fliph },
    { "Pad map",          padmap_names,  2, 0, WHEN_LIVE, "pad.set_map" },
    { "Overlay",          onoff_names,   2, 1, WHEN_LIVE, "vectrex.set_overlay" },
    { "Vectors",          vectors_names, 2, 0, WHEN_LIVE, "vectrex.set_vectors" },
    { "Bloom",            glow_names,    4, 0, WHEN_LIVE, "vectrex.set_bloom" },
    { "Halo",             glow_names,    4, 0, WHEN_LIVE, "vectrex.set_halo" },
    { "Analog shape",     shape_names,   2, 0, WHEN_LIVE, "vectrex.set_shape" },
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

// ---- overlays (the decoder is at the top of this file) -------------------------------------------------------------------------------------------
// The index plane goes into the DDR2 (the app's window + 0x100000 = 0x01100000, 512 bytes a line: vectrex_pixw.v OV_BASE), the 256 compositor
// entries into the core's palette (1 KB behind WBHI 0x03, read back). OVCTL b0 shows it while the 'Overlay' setting is On and one is loaded.
#define OV_DDR_OFF 0x00100000u
#define OVF_DDR_OFF 0x00200000u                  // the full-size plane: 0x01200000 (vectrex_smooth.v OV_BASE)
static uint8_t g_ov_pal[1024];
static bool g_ov_loaded, g_ov_on = true;
static char g_ov_name[64];

static int ov_apply(CoreCtx *c, char *msg, int msglen)
{
    static uint8_t pal[1024];
    bool show = g_ov_loaded && g_ov_on;
    if (show) memcpy(pal, g_ov_pal, sizeof(pal));
    else { memset(pal, 0, sizeof(pal)); memcpy(pal, art_phosphor_entry, 4); }   // entry 0 is every pixel's while the overlay is off
    c->io->wr(VECTREX_OVCTL, 0);
    if (put_slot(c, VECTREX_HI_PAL, 0, pal, sizeof(pal), "overlay palette", msg, msglen)) return 1;
    c->io->wr(VECTREX_OVCTL, show ? 1 : 0);
    return 0;
}

static bool ov_read(void *ctx, uint32_t off, void *buf, uint32_t n) { return ((CoreFile *)ctx)->read(off, buf, n); }
static void ov_line(void *ctx, int y, const uint8_t *idx, const uint8_t *row_a, const uint8_t *row_b)
{
    CoreIo *io = ((CoreCtx *)ctx)->io;
    io->ddr_write(OV_DDR_OFF + (uint32_t)y * OV_STRIDE, idx, OV_LINE_BYTES);
    io->ddr_write(OVF_DDR_OFF + (uint32_t)(2 * y) * OVF_STRIDE, row_a, OVF_W);
    io->ddr_write(OVF_DDR_OFF + (uint32_t)(2 * y + 1) * OVF_STRIDE, row_b, OVF_W);
}

// Loads an .art file (quiet = true: a missing file is no error, as for the automatic overlay of a game)
static int ov_load(CoreCtx *c, const char *path, bool quiet, char *msg, int msglen)
{
    CoreFile *f = c->fs->open(path, false);
    if (!f) {
        if (quiet) return 0;
        snprintf(msg, msglen, "cannot open %s", path);
        return 1;
    }
    ArtReader r = { ov_read, f, fs_size32(f->size()) };
    g_ov_loaded = false;
    c->io->wr(VECTREX_OVCTL, 0);                          // the plane changes under the compositor: off while it does
    int rc = art_decode(r, ov_line, c, g_ov_pal, msg, msglen);
    c->fs->close(f);
    if (rc) return 1;
    const char *b = strrchr(path, '/');
    snprintf(g_ov_name, sizeof(g_ov_name), "%s", b ? b + 1 : path);
    g_ov_loaded = true;
    printf("[vectrex] overlay %s\n", g_ov_name);
    return ov_apply(c, msg, msglen);
}

// The game's own overlay: <same name>.art beside it (as upstream), else none.
static int ov_for_game(CoreCtx *c, const char *path, char *msg, int msglen)
{
    char p[256];
    snprintf(p, sizeof(p), "%s", path);
    char *dot = strrchr(p, '.'), *sl = strrchr(p, '/');
    if (!dot || (sl && dot < sl) || (size_t)(dot - p) + 5 > sizeof(p)) dot = p + strlen(p);
    g_ov_loaded = false;
    strcpy(dot, ".art");
    if (ov_load(c, p, true, msg, msglen)) return 1;
    if (!g_ov_loaded) {
        strcpy(dot, ".ART");
        if (ov_load(c, p, true, msg, msglen)) return 1;
    }
    return g_ov_loaded ? 0 : ov_apply(c, msg, msglen);
}

// Mine Storm (the BIOS, no cartridge): its overlay is looked for in the core's roms folder (where the BIOS is read from): <BIOS file stem>.art, else the first .art whose name,
// lower-cased without spaces, '_' and '-', starts with "minestorm". Quiet: nothing found or unreadable = no overlay, no message. A listing of up to 256 entries.
static void ov_for_bios(CoreCtx *c)
{
    static FsEntryShort ls[256];
    char dir[200], p[FS_PATH_MAX], hit[56] = "";
    if (!rom_own_dir(c->cor_path, dir, sizeof(dir))) return;
    int n = c->fs->list_short(dir, ls, 256);
    for (int i = 0; i < n && i < 256; i++) {
        const char *nm = ls[i].name;
        size_t l = strlen(nm);
        if (ls[i].dir || ls[i].cut || l < 5 || strcasecmp(nm + l - 4, ".art")) continue;
        char k[56];
        size_t m = 0;
        for (size_t j = 0; j < l - 4; j++) if (nm[j] != ' ' && nm[j] != '_' && nm[j] != '-') k[m++] = (char)tolower((unsigned char)nm[j]);
        k[m] = 0;
        bool stem = false;
        for (const char *const *b = roms[0].names; *b; b++)
            if (strlen(*b) == l && !strncasecmp(nm, *b, l - 4)) stem = true;       // exec_rom.art for exec_rom.bin (same length, the extension is the only difference)
        if (stem || (!hit[0] && !strncmp(k, "minestorm", 9))) snprintf(hit, sizeof(hit), "%s", nm);
        if (stem) break;
    }
    char msg[120] = "";
    if (hit[0] && snprintf(p, sizeof(p), "%s/%s", dir, hit) < (int)sizeof(p) && !ov_load(c, p, true, msg, sizeof(msg)))
        printf("[vectrex] BIOS overlay %s\n", hit);
}

static int op_set_overlay(CoreCtx *c, const OpArgs &a, OpOut &o) { g_ov_on = a.i(0) != 0; return ov_apply(c, o.msg, o.msglen) ? OPE_FAILED : OPE_OK; }
static int op_overlay(CoreCtx *c, const OpArgs &a, OpOut &o) { return ov_load(c, a.s(0), false, o.msg, o.msglen) ? OPE_FAILED : OPE_OK; }
static bool g_r60 = true;                                 // VXMODE b6: the idle raster is the 60 Hz one (rtl/trx/vectrex_core.v)
static uint8_t vx_value();
static int op_set_system(CoreCtx *c, const OpArgs &a, OpOut &)
{
    const int v = a.i(0);
    const int sys = (v == 1) ? VID_SYS_PAL50 : VID_SYS_NTSC60;
    picture_set_system(c, sys);                            // as the SNES: no C64_VIDEOFORMAT write, the System Mode (sys_clk, the synthesizer's reference) stays PAL
    g_r60 = (sys == VID_SYS_NTSC60);
    c->io->wr(VECTREX_VXMODE, vx_value());
    return OPE_OK;
}
// PX_AVOPT (vectrex_regs.h): HDMI black is always requested; the gateware applies it only while the host's Analog item is RGB / S-Video (or From Host with one of them) and the
// shown picture is the game's (portrait), so the menu and an HDMI-only setup are unaffected. Written at the core's start (release) and when the shape changes.
static bool g_sidebars = true;
static void avopt_apply(CoreCtx *c)
{
    const uint8_t v = (uint8_t)(VECTREX_AVOPT_HDMI_BLACK | (g_sidebars ? VECTREX_AVOPT_SIDEBARS : 0));
    for (uint32_t i = 0; i < 4; i++) c->io->wr(VECTREX_PX_AVOPT + i, i == 0 ? v : 0);   // byte 3 commits
}
static int op_set_shape(CoreCtx *c, const OpArgs &a, OpOut &) { g_sidebars = a.i(0) == 0; avopt_apply(c); return OPE_OK; }
static const ArgSpec vsys_arg[] = { ARG_INT("value", 0, 1) };
static const ArgSpec ov_on_arg[] = { ARG_INT("value", 0, 1) };
static const ArgSpec glow_arg[] = { ARG_INT("value", 0, 3) };

// ---- vectors: Standard (the 424 x 540 picture) or Smooth (848 x 1080, vectrex_smooth.v) -----------------------------------------------------
// The core's VXMODE b0 picks the gateware; Video::select_picture shows the matching picture (as the C128 does for its two video chips).
static bool g_smooth;
static int g_bloom, g_halo;                                // VXMODE b3:2, b5:4 (the smooth picture's glow)
static uint8_t vx_value() { return (uint8_t)((g_smooth ? 1 : 0) | (g_r60 ? 0x40 : 0) | ((g_bloom & 3) << 2) | ((g_halo & 3) << 4)); }
static void vectors_apply(CoreCtx *c)
{
    c->io->wr(VECTREX_VXMODE, vx_value());
    if (!c->video) return;
    c->video->select_picture(g_smooth ? 1 : 0);
    if (c->started && !c->menu_open && !c->frozen) c->video->show();
}
static int op_set_vectors(CoreCtx *c, const OpArgs &a, OpOut &) { g_smooth = a.i(0) != 0; vectors_apply(c); return OPE_OK; }
static int op_set_bloom(CoreCtx *c, const OpArgs &a, OpOut &) { g_bloom = a.i(0) & 3; c->io->wr(VECTREX_VXMODE, vx_value()); return OPE_OK; }
static int op_set_halo(CoreCtx *c, const OpArgs &a, OpOut &) { g_halo = a.i(0) & 3; c->io->wr(VECTREX_VXMODE, vx_value()); return OPE_OK; }
// the smooth picture: 848 x 1080 at 1:1, centred; four buffers at FB2_BASE / FB2_STRIDE (the core's reset values)
static const VideoDesc smooth_video = { 848, 1080, 1, 536, 0, VECTREX_FB2_ADDR, VECTREX_FB2_STRIDE_BYTES, 4,
                                        VECTREX_FB2_LATEST, VECTREX_FRAME2_SEQ, VECTREX_FB2_BASE, VECTREX_FB2_STRIDE, 0, 0, 0 };

// ---- control -------------------------------------------------------------------------------------------------------------------------------------
static int vectrex_init(CoreCtx *c, char *, int)
{
    c->io->wr(VECTREX_CTRL, VECTREX_CTRL_RESET);
    c->io->mode_reset(true);
    return 0;
}
static int vectrex_release(CoreCtx *c, char *msg, int msglen)
{
    if (!c->program_loaded && !g_ov_loaded) ov_for_bios(c);   // no cartridge = Mine Storm: its overlay, unless one is loaded (the person's choice stays)
    if (g_ov_loaded) ov_apply(c, msg, msglen);             // a reloaded core starts with the power-up palette and the overlay off
    c->io->wr(VECTREX_VXMODE, vx_value());                 // ... and with standard vectors, no glow
    avopt_apply(c);                                        // HDMI black in game while the analogue port is on, side bars (setting)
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
    if (ov_for_game(c, path, msg, msglen)) {
        printf("[vectrex] overlay not loaded: %s\n", msg);   // the game runs without it; the reason is in the log
        msg[0] = 0;
    }
    return boot_finish(c, msg, msglen);
}
static int op_run(CoreCtx *c, const OpArgs &a, OpOut &o) { return vectrex_run(c, a.s(0), o.msg, o.msglen) ? OPE_FAILED : OPE_OK; }
static const ArgSpec run_args[] = { ARG_PATH("path") };
static const OpBind run_bind[] = { B_FILE("path") };
static const FileAction cart_actions[] = { { "Run", "vectrex.run", run_bind, 1, true } };
static const FileAction art_actions[] = { { "Load overlay", "vectrex.overlay", run_bind, 1, true } };
static const FileType filetypes[] = { { ".vec", cart_actions, 1 }, { ".gam", cart_actions, 1 }, { ".bin", cart_actions, 1 }, { ".art", art_actions, 1 } };

static void vectrex_register(OpRegistry &r)
{
    r.contributor("vectrex");
    r.add_op("vectrex.put_bios", rom_arg, 1, op_put_bios);
    r.add_op("vectrex.run", run_args, 1, op_run);
    r.add_op("vectrex.overlay", run_args, 1, op_overlay);
    r.add_op("vectrex.set_system", vsys_arg, 1, op_set_system);
    r.add_op("vectrex.set_overlay", ov_on_arg, 1, op_set_overlay);
    r.add_op("vectrex.set_vectors", ov_on_arg, 1, op_set_vectors);
    r.add_op("vectrex.set_bloom", glow_arg, 1, op_set_bloom);
    r.add_op("vectrex.set_halo", glow_arg, 1, op_set_halo);
    r.add_op("vectrex.set_shape", ov_on_arg, 1, op_set_shape);
}

// T162 D3: the state block of the bug report. Side-effect-free reads only.
static const ReportReg report_regs[] = {
    { "CTRL (b0 reset, b1 halt, b2 load)", VECTREX_CTRL, 1 }, { "CFG", VECTREX_CFG, 1 }, { "STATUS (b0 in reset, b1 held, b2 load)", VECTREX_STATUS, 1 },
    { "FRAMES", VECTREX_FRAMES, 2 }, { "FB_LATEST", VECTREX_FB_LATEST, 1 }, { "FRAME_SEQ", VECTREX_FRAME_SEQ, 1 }, { "FB_OVERRUNS", VECTREX_FB_OVERRUNS, 2 }, { "Beam samples drawn", VECTREX_BEAM, 2 },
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
    settings, 11,
    tasks, 4,
    filetypes, 4,
    0, 0,                                      // media slots
    // 424 x 540 (vectrex_comp.v: upstream's 1080p raster at half size, overlay and beam) shown 2 x 2 = 848 x 1080, centred on 1920 x 1080;
    // the buffers are the core's reset values of FB_BASE / FB_STRIDE
    { 424, 540, 2, 536, 0, VECTREX_FB_ADDR, VECTREX_FB_STRIDE_BYTES, 4, VECTREX_FB_LATEST, VECTREX_FRAME_SEQ, VECTREX_FB_BASE, VECTREX_FB_STRIDE },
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
    &smooth_video, false, 0,                   // alt_video (the smooth picture), no_tone, rom_key
    0,                                         // machine_info
};
#endif   // VECTREX_ART_TEST
