// Copy of the Defender app's hk_defaults.h (host 0.3.0, T239 D17: every core holds its own copy of the shared original)
// The Vectrex's default hotkey map (T181 D3). Key indices as hotkeys.h: 0-63 = col * 8 + row, 64 = RESTORE.
#ifndef COREAPP_HK_DEFAULTS_H
#define COREAPP_HK_DEFAULTS_H

#include "hotkeys.h"

// matrix indices used below
#define HKK_CTRL 58
#define HKK_R 17
#define HKK_P 41
#define HKK_PLUS 40
#define HKK_MINUS 43

// The digit keys: CTRL + 1..8 are the colours and CTRL + 9 / 0 reverse on / off in the C64-type cores.
#define HKO_DIGITS ((1ull << 56) | (1ull << 59) | (1ull << 8) | (1ull << 11) | (1ull << 16) | (1ull << 19) | (1ull << 24) | (1ull << 27) | (1ull << 32) | (1ull << 35))

// The consoles take no key of the keyboard: the C64's map does not collide with anything. No swap key (T282 R10: the Vectrex has no "Joystick ports" setting).
static const HkSpec hk_console = {
    { HKK_CTRL, HK_NONE, { HK_RESTORE, HKK_PLUS, HKK_MINUS, HKK_R, HK_NONE, HKK_P, HK_NONE } }, 0, 0, 0, 0, 0, 0, true };

#endif
