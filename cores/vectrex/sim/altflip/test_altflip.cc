// The smooth picture is flipped: Video::poll with an alternative picture that has frame buffers and frame registers of its own (tools/sdk_alt_flips.py makes the change in a copy of the SDK package).
// The pictures are the Vectrex's: 424 x 540 at 2 x 2, and 848 x 1080 at 1:1 (vectrex.cc smooth_video); register offsets are the test's.
#include "check.h"
#include "fakes.h"
#include "video.h"
#include "videomode.h"

int main()
{
    static const VideoDesc prim = { 424, 540, 2, 536, 0, 0x01D00000u, 0x100000u, 4, 0x10, 0x11, 0, 0, 2, 0, 0 };
    static const VideoDesc altb = { 848, 1080, 1, 536, 0, 0x01400000u, 0x200000u, 4, 0x20, 0x21, 0, 0, 2, 0, 0 };
    FakeIo io;
    PxRec px;
    Video w(prim, &px, &io);
    w.set_alt(&altb);
    w.init();
    w.set_mode(VID_HDMI_1080P, VID_SYS_PAL50);
    w.show();
    io.regs[0x21] = 5;                             // its frame count is already 5 when it is selected: the first poll still takes its frame
    io.regs[0x20] = 0x82;
    w.select_picture(1);
    CHECK_EQ(px.last(PX_FRONT), 0x01400000u);
    CHECK_EQ(px.last(PX_SIZE), (1080u << 16) | 848u);
    CHECK(w.poll());
    CHECK_EQ(px.last(PX_BACK), 0x01400000u + 2u * 0x200000u);
    for (int n = 0; n < 8; n++) {                  // every new frame is shown, each once
        io.regs[0x20] = (uint8_t)(0x80 | (n & 3));
        io.regs[0x21] = (uint8_t)(6 + n);
        CHECK(w.poll());
        CHECK_EQ(px.last(PX_BACK), 0x01400000u + (uint32_t)(n & 3) * 0x200000u);
        CHECK(!w.poll());
    }
    io.regs[0x10] = 0x83;                          // the primary's registers do not move the alternative
    io.regs[0x11] = 9;
    CHECK(!w.poll());
    w.select_picture(0);
    CHECK(w.poll());                               // the primary goes on with its own newest frame
    CHECK_EQ(px.last(PX_BACK), 0x01D00000u + 3u * 0x100000u);
    DONE("test_altflip");
}
