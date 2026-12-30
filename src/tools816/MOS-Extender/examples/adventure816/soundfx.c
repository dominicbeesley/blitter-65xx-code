#include "types.h"
#include <stdint.h>

/* Replace this with your platform's hardware write (e.g., I/O port or GPIO strobe) */
void sn76489_write(__reg("a") uint8_t byte) = "\tphp\n\tsei\n\tsep #$30\n\ta8\n\tx8\n\n\ttax\n\tlda #$FF\n\tsta >$FFFE43\n\tlda >$FFFE40\n\ttxa\t\n\tsta >$FFFE4F\n\tlda #0\n\tsta >$FFFE40\n\tlda >$FFFE40\n\tlda >$FFFE40\n\tlda >$FFFE40\n\tlda >$FFFE40\n\tlda >$FFFE40\n\tlda >$FFFE40\n\tlda >$FFFE40\n\tlda >$FFFE40\n\tlda #8\n\tsta >$FFFE40\n\tlda >$FFFE40\n\tlda >$FFFE40\n\tlda >$FFFE40\n\tlda >$FFFE40\n\tlda >$FFFE40\n\tlda >$FFFE40\n\tlda >$FFFE40\n\tlda >$FFFE40\n\tplp\n\ta16\n\tx16\n";

/* Helper macros to make the bytecode array readable */
#define TONE_LO(ch, n)  (0x80 | ((ch) << 5) | ((n) & 0x0F))
#define TONE_HI(n)      (((n) >> 4) & 0x3F)
#define VOL(ch, atten)  (0x90 | ((ch) << 5) | ((atten) & 0x0F))
#define WAIT(ticks)     (ticks)
#define END_SFX         0x00

/*
 * Pre-calculated frequency dividers for 4.0 MHz BBC Micro clock:
 *   880 Hz (Fundamental)    -> N = 142 (0x08E) -> 880.28 Hz
 *  1318 Hz (1.5x Overtone)  -> N = 95  (0x05F) -> 1315.79 Hz
 *  2430 Hz (2.78x Clang)    -> N = 51  (0x033) -> 2450.98 Hz
 */
const uint8_t sfx_bell_data[] = {
    /* Strike: Set inharmonic frequencies & max volume (0) on all 3 channels */
    TONE_LO(0, 142), TONE_HI(142), VOL(0, 0),
    TONE_LO(1, 95),  TONE_HI(95),  VOL(1, 0),
    TONE_LO(2, 51),  TONE_HI(51),  VOL(2, 0),
    WAIT(2), /* 40ms at 50Hz VSync */

    /* High metallic clang (Ch 2) drops off rapidly */
    VOL(0, 1), VOL(1, 2), VOL(2, 5),
    WAIT(2),

    VOL(0, 2), VOL(1, 4), VOL(2, 10),
    WAIT(3),

    /* Clang silenced (15), middle overtone (Ch 1) fading */
    VOL(0, 3), VOL(1, 6), VOL(2, 15),
    WAIT(3),

    VOL(0, 4), VOL(1, 8),
    WAIT(4),

    VOL(0, 5), VOL(1, 11),
    WAIT(4),

    /* Middle overtone silenced, pure fundamental (Ch 0) rings out */
    VOL(0, 6), VOL(1, 15),
    WAIT(5),

    VOL(0, 7),  WAIT(5),
    VOL(0, 8),  WAIT(6),
    VOL(0, 9),  WAIT(6),
    VOL(0, 10), WAIT(7),
    VOL(0, 11), WAIT(8),
    VOL(0, 12), WAIT(9),
    VOL(0, 13), WAIT(10),
    VOL(0, 14), WAIT(12),

    /* Mute all channels and stop */
    VOL(0, 15), VOL(1, 15), VOL(2, 15),
    END_SFX
};

/* State Machine Context */
typedef struct {
    const uint8_t *ptr;
    uint8_t wait_ticks;
    BOOL active;
} sfx_player_t;

static sfx_player_t state_player = { 0 };

/* Call this to trigger the bell */
void sfx_play(const uint8_t *data) {
    state_player.ptr = data;
    state_player.wait_ticks = 0;
    state_player.active = TRUE;
}

void sfx_init(void) {
    state_player.ptr = 0;
    state_player.active = FALSE;
}

/* Call this once every 20ms (50Hz) from your main loop or VBlank ISR */
void sfx_update50Hz(void) {
    if (!state_player.active) {
        return;
    }

    /* Count down active delay */
    if (state_player.wait_ticks > 0) {
        state_player.wait_ticks--;
        return;
    }

    /* Process commands until we hit a WAIT or END_SFX */
    while (state_player.active) {
        uint8_t cmd = *state_player.ptr++;

        if (cmd == END_SFX) {
            state_player.active = FALSE;
            return;
        }

        if ((cmd & 0x80) == 0) {
            /* Delay command (0x01 - 0x7E): subtract 1 since this tick counts */
            state_player.wait_ticks = cmd - 1;
            return;
        }

        /* Write latch byte to SN76489 */
        sn76489_write(cmd);

        /* If bit 4 is 0 (and not noise channel 0xE0), it's a 2-byte tone write */
        if ((cmd & 0x10) == 0 && (cmd & 0x60) != 0x60) {
            sn76489_write(*state_player.ptr++);
        }
    }
}