/*
MIT License

Copyright (c) 2023 Dossytronics
https://github.com/dominicbeesley/blitter-65xx-code

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
*/

#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>

#include "oslib-ext.h"

#include "hardware816.h"
#include "adv_globals.h"
#include "dma.h"


#include "adval.h"
#include "sprite.h"
#include "screenmaths.h"
#include "tile_map.h"

#include "mapdef.h"
#include "all_maps.h"
#include "text.h"
#include "aeris_prog_scroll.h"
#include "text2.h"
#include "regs.h"
#include "types.h"
#include "game_state.h"
#include "soundfx.h"

///TODO: move this to a library
size_t __write(int h, const char *p, size_t l) {
        size_t i = 0;
        while (i < l) {
                char c = *p++;
                if (c == '\n')
                        xos_newl();
                else
                        xos_wrch(c);
                i++;
        }
        return i;
}


extern int16_t char_y, char_x;

static uint8_t dblbuf_try(uint8_t v_ff, uint8_t v_fb) {
        WR8_FF_TEST(v_ff);              /* SYS screen, shadowed into HDMI bank 0 (FA) */
        WR8_FB_TEST(v_fb);              /* HDMI bank 1 if double buffered, else FA again */
        return (RD8_FA_TEST() & 0xFF) == v_ff
            && (RD8_FB_TEST() & 0xFF) == v_fb;
}

/* 1 if FF writes reach FA and FB is a separate HDMI bank */
uint8_t dblbuf_detect(void) {
        uint8_t sa = RD8_FA_TEST(), sb = RD8_FB_TEST(), sf = RD8_FF_TEST();
        uint8_t r = dblbuf_try(0x55, 0xAA) && dblbuf_try(0xAA, 0x55);
        WR8_FF_TEST(sf);                /* restore: FF first (also rewrites FA) */
        WR8_FB_TEST(sb);
        WR8_FA_TEST(sa);
        return r;
}

void debug(unsigned int x)
{
	// FE35 now used for ROM mapping!
	//*((byte *)0xFE35) = x;
}


uint8_t charspr_ix, charspr_offs;
uint16_t framectr;
uint8_t talking;

void wait_vsync() {
	xos_byte(19, 0, 0);
}

#define X_START	18
#define X_MAX	160-16
#define Y_START	28
#define Y_MAX	259


#define CHAR_TILE_DN_IX 0x00
#define CHAR_TILE_RT_IX 0x04
#define CHAR_TILE_UP_IX 0x08
#define CHAR_TILE_LT_IX 0x0C

#define KEY_DN 0x01
#define KEY_RT 0x02
#define KEY_UP 0x04
#define KEY_LT 0x08
#define KEY_JOY 0x10
#define KEY_SLOW 0x20
#define KEY_TALK 0x40

BOOL	slow = FALSE;
uint8_t char_keyspressed;
uint8_t char_facing;
uint8_t joy = 0;						//disabled
uint8_t joystick_facing;
uint8_t char_mask_tmp;

uint8_t tmp_ix, tmp_iy;

char text_buf[256];

const uint8_t keys[] = { 
	0xE8, // ?
	0xC2, // X
	0xC8, // *
	0xE1, // Z 
	0xC5, // J
	0xD1, // S
	0xE2, // space
};

void char_init() {
	charspr_ix = 0;
	charspr_offs = 0;
	char_facing = 0;
	char_x = X_START;
	char_y = Y_START;
}


#define OVERLAP_X (CHARAC_SZ_X / 2)	// furthest sideways a gap is looked for
#define OVERLAP_Y (CHARAC_SZ_Y / 2)
#define NUDGE_X SPEED_X			// most pixels nudged sideways per frame
#define NUDGE_Y SPEED_Y
#define SPEED_X 3
#define SPEED_Y 4

uint8_t mag(int8_t x) {
	if (x > 0)
		return x;
	else
		return -x;
}

void face(uint8_t direction)
{
	char_facing = 1;
	char_mask_tmp = 1;
	charspr_offs = 0;
	tmp_iy = 0;
	while (char_mask_tmp & 0x0F) {
		if (direction & char_mask_tmp)
		{
			char_facing = char_mask_tmp;
			charspr_offs = tmp_iy;
			return;
		}
		tmp_iy+=4;
		char_mask_tmp = char_mask_tmp << 1;
	}
}


// Try to move the character to (x, y). Returns 1 if the spot was free.
// A teleport inside colcheck sets teleported and char_x/char_y itself, so
// leave those alone then; callers stop as soon as teleported is set.
static uint8_t try_move(int16_t x, int16_t y) {
	if (colcheck_at(x, y, TRUE))
		return 0;
	if (!teleported) {
		char_x = x;
		char_y = y;
	}
	return 1;
}

// Move up to n pixels in steps of (sx, sy), stopping at the first blocked
// pixel. Returns the number of pixels moved.
static uint8_t step(int8_t sx, int8_t sy, uint8_t n) {
	uint8_t moved = 0;
	while (moved < n && !teleported && try_move(char_x + sx, char_y + sy))
		moved++;
	return moved;
}

static int8_t sign(int16_t v);

// Where the last nudge search found no gap: pushing into a flat wall gives
// the same answer every frame, so don't repeat the search until the
// character or the direction changes.
static int16_t nogap_x, nogap_y;
static int8_t nogap_sx, nogap_sy;

// The way ahead (sx, sy) is blocked. Look for the nearest sideways offset d
// (along +-(px, py), up to "overlap" pixels) at which one pixel ahead would
// be clear. If there is one, slide towards it by at most d (no overshoot)
// and n pixels, then go on forwards up to "fwd" pixels in the same frame, so
// rounding a corner is one smooth diagonal glide. Nearest first, so the
// choice doesn't flip between frames. Returns 1 if it moved.
static uint8_t nudge(int8_t sx, int8_t sy, int8_t px, int8_t py,
		uint8_t overlap, uint8_t n, uint8_t fwd) {
	uint8_t d;
	int8_t side;

	if (char_x == nogap_x && char_y == nogap_y
	    && sx == nogap_sx && sy == nogap_sy)
		return 0;

	for (d = 1; d <= overlap; d++) {
		for (side = 1; side >= -1; side -= 2) {
			if (!colcheck_at(char_x + sx + side * px * d,
					 char_y + sy + side * py * d, FALSE)
			    && step(side * px, side * py, d < n ? d : n)) {
				if (!teleported)
					step(sx, sy, fwd);
			return 1;
			}
		if (teleported)
			return 1;
		}
	}

	nogap_x = char_x;
	nogap_y = char_y;
	nogap_sx = sx;
	nogap_sy = sy;
	return 0;
}

// The full step (dx, dy) is blocked; only now do the finer checks.
static uint8_t blocked_move(int16_t dx, int16_t dy) {
	uint8_t moved;

	if (dx && dy) {
		// diagonal: slide along the wall on whichever axis is clear
		if (try_move(char_x + dx, char_y) || teleported)
			return 1;
		if (try_move(char_x, char_y + dy) || teleported)
			return 1;
		// neither: close up to the corner a pixel at a time
		moved = step(sign(dx), 0, mag(dx) - 1);
		if (!teleported)
			moved += step(0, sign(dy), mag(dy) - 1);
		return moved;
	}

	// one axis: try to slip round the obstacle first
	if (dx) {
		if (nudge(sign(dx), 0, 0, 1, OVERLAP_Y, NUDGE_Y, mag(dx)) || teleported)
			return 1;
		return step(sign(dx), 0, mag(dx) - 1);	// no gap: close up to it
	}
	if (nudge(0, sign(dy), 1, 0, OVERLAP_X, NUDGE_X, mag(dy)) || teleported)
		return 1;
	return step(0, sign(dy), mag(dy) - 1);
}

static int8_t sign(int16_t v) {
	return (v > 0) - (v < 0);
}


void char_move(void) {

	uint8_t ret = 0;
	int16_t dx = 0;
	int16_t dy = 0;
	uint8_t obX, obY;

	teleported = 0;
	patched = 0;

	/* scan keys */
	char_keyspressed = 0;
	char_mask_tmp = 1;
	for (tmp_ix = 0; tmp_ix < sizeof(keys) / sizeof(keys[0]); tmp_ix++)
	{
		obX = keys[tmp_ix];
		obY = 0;
		xos_byte_ret(0x79, &obX, &obY);
		if (obX & 0x80) {
			char_keyspressed |= char_mask_tmp;
		}

		char_mask_tmp = char_mask_tmp << 1;
		tmp_iy += 4;
	}

	// work out which way we are facing and if still going that way stay facing that way
	// facing is always _one_ of up,down,left,rt
	if (char_keyspressed) {
		if (!(char_keyspressed & char_facing)) {
			face(char_keyspressed);
		}
	}

	//get rid of conflicting keys
	if (((KEY_LT + KEY_RT) & char_keyspressed) == (KEY_LT + KEY_RT))
	{
		char_keyspressed &= (~(KEY_LT + KEY_RT)) | char_facing;
	}
	if (((KEY_UP + KEY_DN) & char_keyspressed) == (KEY_UP + KEY_DN))
	{
		char_keyspressed &= (~(KEY_UP + KEY_DN)) | char_facing;
	}

	
	if (KEY_JOY & char_keyspressed) {
		if (!(joy & 2)) {
			joy ^= 1;
		}
		joy |= 2;
	} else {
		joy = joy & ~2;
	}


	if (joy) {
		/* joystick control */
		dx = (int8_t)adval8(1);	// signed -4..3 returned as unsigned char
		if (dx > 0)
			dx--;
		else if (dx < 0)
			dx++;
		dy = (int8_t)adval8(2);	// signed -4..3 returned as unsigned char
		if (dy > 0)
			dy--;
		else if (dy < 0)
			dy++;
		
		if (dx != 0 || dy != 0)
		{
			joystick_facing = 0;
			if (mag(dx) > mag(dy)) {
				if (dx > 0)
					joystick_facing |= KEY_RT;
				else if (dx < 0)
					joystick_facing |= KEY_LT;
			}
			else {
				if (dy > 0)
					joystick_facing |= KEY_DN;
				else if (dy < 0)
					joystick_facing |= KEY_UP;
			}
			if (!joystick_facing)
				joystick_facing = 1;
			face(joystick_facing);
		}
	}
	
	if (char_keyspressed & KEY_SLOW)
		slow = !slow;
	if (char_keyspressed & KEY_TALK)
		talking = !talking;

	if (char_keyspressed & KEY_RT)
		dx = (slow)?1:SPEED_X;
	else if (char_keyspressed & KEY_LT)
		dx = (slow)?-1:-SPEED_X;

	if (char_keyspressed & KEY_DN)
		dy = (slow)?1:SPEED_Y;
	else if (char_keyspressed & KEY_UP)
		dy = (slow)?-1:-SPEED_Y;

	if (dx || dy) {
		uint8_t moved;

		colcheck_hilite = 1;	// debug: show the tile hit by the first probe

		// the usual case: the whole step is clear, one check
		moved = try_move(char_x + dx, char_y + dy);
		if (!moved && !teleported)
			moved = blocked_move(dx, dy);
		if (teleported)
			return;

		if (moved) {
			charspr_ix++;
			charspr_ix&=0xF;
		} else
			charspr_ix=0;

		// recenter the room
		set_offset(FALSE, char_x, char_y);

		if (char_x >= map_width_px) {
			if (map_cur && map_cur->east)
				set_map(map_cur->east);
			char_x = 2;
		} else if (char_x < 0) {
			if (map_cur && map_cur->west)
				set_map(map_cur->west);
			char_x = map_width_px - 2;
		}


		if (char_y >= map_height_px) {
			if (map_cur && map_cur->south)
				set_map(map_cur->south);
			char_y = 2;
		} else if (char_y < 0) {
			if (map_cur && map_cur->north)
				set_map(map_cur->north);
			char_y = map_height_px - 2;
		}

	} else {
		charspr_ix=0;
	}

}

uint8_t prev_cfs_to;

uint8_t dblbuf_enable;
uint8_t dblbuf_flag;

typedef struct buf_state {
	mapdef_t *map_cur;
	int16_t tile_off_x;
	int16_t tile_off_y;
	uint16_t screen_base;
} buf_state_t;

buf_state_t bufstate_arr[2];
buf_state_t *bufstate = &bufstate_arr[0];

/* Frames since the last call (handles counter wrap via 8-bit maths). */
uint8_t frames_elapsed(void)
{
    uint8_t now = REG8_SYSV_CFS_CTR();
    uint8_t n   = prev_cfs_to - now;    /* down-counter: earlier minus now */
    prev_cfs_to = now;
    return n;
}

void scr_flip() {
	if (!dblbuf_enable) {
		dblbuf_flag = 0;
		WR8_CS_BLIT_ADDR_C_BANK((uint32_t)DMA_SCR_SHADOW >> 16);
		dma_copy_block(1, (void *)(((uint32_t)DMA_SCR_SHADOW)+0x3000), (void *)0xFF3000,0x5000);
	}
	else if (dblbuf_flag == 0) {
		dblbuf_flag = 1;
		WR8_CS_BLIT_ADDR_C_BANK(0xFB);
		bufstate = &bufstate_arr[0];		
	} else {
		dblbuf_flag = 0;
		WR8_CS_BLIT_ADDR_C_BANK(0xFA);
		bufstate = &bufstate_arr[1];		
	}

	// set min/max ready for main screen blits
	WR16_CS_BLIT_ADDR_CD_MIN(0x3000);
	WR16_CS_BLIT_ADDR_CD_MAX(0x8000);

}


uint8_t prev_cfs_to;
uint16_t screen_base2;

int main(void) {


	talking = 0;

	setvbuf(stdout, NULL, _IONBF, 0);

	xos_byte(0x90, 0, 0); //interlace off
	xos_byte(0xD2, 1, 0); //MOS sound off

	xos_wrch(22);
	xos_wrch(2);

	// lose the left most 16 pixels for scroll wrap
	WR8_NULA_CTL_AUX(0x39);

	WR8_AERIS_PROGBASE_BANK((uint32_t)aeris_prog_scroll >> 16);
	WR16_AERIS_PROGBASE((uint16_t)aeris_prog_scroll);
	WR8_AERIS_CTL(0x80);	

	teleported = 0;
	patched = 0;
	patched_prev = 0;
	screen_base = SCR_BASE;

	dblbuf_enable = dblbuf_detect();
	dblbuf_flag = 0;
	scr_flip();

	spr_init();

	set_map(&scoreb_def);
	//score board background
	// all score blitting to be done in wrap mode for HW scroll
	WR16_CS_BLIT_ADDR_CD_MIN(0x2880);
	WR16_CS_BLIT_ADDR_CD_MAX(0x3000);
	if (dblbuf_enable)
		WR8_CS_BLIT_ADDR_C_BANK(0xFA);
	draw_scoreback(map_ptr, SCORE_BASE);


	if (!dblbuf_enable) {
		dma_clear(DMA_SCR_SHADOW, 0xF0, 0x5000-1);
	} else {
		dma_clear((void *)0xFB3000, 0xFF, 0x5000-1);
		dma_clear((void *)0xFA3000, 0xFF, 0x5000-1);
	}

	set_map(&home_def);
	set_offset(TRUE, char_x, char_y);


	// draw background
	scr_flip();
	screen_base = SCR_BASE;
	bufstate->screen_base = screen_base;
	bufstate->map_cur = map_cur;
	bufstate->tile_off_x = tile_off_x;
	bufstate->tile_off_y = tile_off_y;
	draw_map(map_ptr_offset);
	draw_front_nosave(0x02);
	// draw background on 2nd buffer
	scr_flip();
	screen_base = SCR_BASE;
	bufstate->screen_base = screen_base;
	bufstate->map_cur = map_cur;
	bufstate->tile_off_x = tile_off_x;
	bufstate->tile_off_y = tile_off_y;
	draw_map(map_ptr_offset);
	draw_front_nosave(0x02);

	char_init();

	// clear restore
	spr_restore_init();
	sfx_init();
	//sfx_play(sfx_bell_data);

	while (1) {
		sfx_update50Hz();
		// waits (interrupts off) for the end of the scoreboard, then sets the
		// next frame's scroll and shows the buffer just drawn
		aeris_scroll_waitvsync(screen_base2, (scroll_off_y & 0x7) ^ 0x7,
			(scroll_off_x & 1) ? 0 : 4, dblbuf_enable ? dblbuf_flag : -1);

//		WR8_CRTC_IX(12);
//		WR8_CRTC_DAT(screen_base2 >> 11);
//		WR8_CRTC_IX(13);
//		WR8_CRTC_DAT((screen_base2 >> 3));

		scr_flip();


		spr_restore(dblbuf_flag);

		patched_prev = patched;
		patched = FALSE;
		char_move();

		screen_base = bufstate->screen_base;
		if (!patched && !patched_prev && bufstate->map_cur == map_cur && tile_off_x == bufstate->tile_off_x + 1 && bufstate->tile_off_y == tile_off_y) {
			// it's just a jump to the left
			SCRINC(screen_base, 64);
			draw_map_col(map_ptr_offset, ROOM_SZ_X-1);
			draw_front_nosave_col(0x02, ROOM_SZ_X-1);
		} else if (!patched && !patched_prev && bufstate->map_cur == map_cur && tile_off_x == bufstate->tile_off_x - 1 && bufstate->tile_off_y == tile_off_y) {
			// a step to the right
			SCRDEC(screen_base, 64);
			draw_map_col(map_ptr_offset, 0);
			draw_front_nosave_col(0x02, 0);
		} else if (!patched && !patched_prev && bufstate->map_cur == map_cur && tile_off_y == bufstate->tile_off_y + 1 && bufstate->tile_off_x == tile_off_x) {
			// it's just a jump to the left
			SCRINC(screen_base, 640*3);
			draw_map_row(map_ptr_offset, ROOM_SZ_Y-1);
			draw_front_nosave_row(0x02, ROOM_SZ_Y-1);
		} else if (!patched && !patched_prev && bufstate->map_cur == map_cur && tile_off_y == bufstate->tile_off_y - 1 && bufstate->tile_off_x == tile_off_x) {
			// a step to the right
			SCRDEC(screen_base, 640*3);
			draw_map_row(map_ptr_offset, 0);
			draw_front_nosave_row(0x02, 0);
		} else if (patched || patched_prev || bufstate->map_cur != map_cur || bufstate->tile_off_x != tile_off_x || bufstate->tile_off_y != tile_off_y) {
			screen_base = SCR_BASE;
			// re draw background
			draw_map(map_ptr_offset);
			draw_front_nosave(0x02);
		}

		bufstate->screen_base = screen_base;
		bufstate->map_cur = map_cur;
		bufstate->tile_off_x = tile_off_x;
		bufstate->tile_off_y = tile_off_y;

		spr_save_start(dblbuf_flag);

		int16_t s_char_x = char_x - TILE_X_SZ * tile_off_x;
		int16_t s_char_y = char_y - TILE_Y_SZ * tile_off_y;

		charac_spr_plot_start();
		charac_spr_plot(s_char_x, s_char_y, 16); // shadow
		charac_spr_plot(s_char_x, s_char_y, charspr_offs + (charspr_ix >> 2));

		draw_front(0x01);

		spr_save_end(dblbuf_flag);


		if (talking) {
			uint16_t s = XY_to_dma_scr_adr16(TILE_X_SZ * 2, TILE_Y_SZ * 2);
			draw_book((uint8_t *)((uint32_t)DMA_TILE_MAP + (uint32_t)book_def.binary_offs + book_def.size.w * book_def.size.h), s, 7, 6);

			t2_setwindow(40, 56, 96, 80);
			t2_plot_cstr("Once upon a time there was an enchanted house in a forest. It was made of Lidl hazelnut biscuits that mum ate.");
		}


		screen_base2 = screen_base;
		SCRINC(screen_base2, ((scroll_off_x & 0x0E) << 2) + ((scroll_off_y & 0x18) * 80));

		// all score blitting to be done in wrap mode for HW scroll
		WR16_CS_BLIT_ADDR_CD_MIN(0x2880);
		WR16_CS_BLIT_ADDR_CD_MAX(0x3000);

		if (dblbuf_enable)
			WR8_CS_BLIT_ADDR_C_BANK(0xFA);
		setcursor(SCORE_BASE+64+4);

		plot_hex8(frames_elapsed());
		plot_hex8(gamestate_flags[0]);

//		sprintf(text_buf, "(%d %d) (%d %d) (%d %d). ", tile_off_x, tile_off_y, char_x, char_y, scroll_off_x, 0);
//		plot_cstr(text_buf);
//		setcursor(c + 640);
//		sprintf(text_buf, "%04x %04x %d", screen_base2, screen_base, (int)(prev_cfs_to - *((volatile uint8_t *)0x0000240)));
//		plot_cstr(text_buf);
		framectr++;
	}
}



