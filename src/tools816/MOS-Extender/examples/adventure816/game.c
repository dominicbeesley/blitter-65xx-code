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

DECL_WR8(WR8_CS_BLIT_ADDR_C_BANK, CS_BLIT_ADDR_C+2)
DECL_WR8(WR8_CS_SEQCTL_IX, 0xFBFE02)
DECL_WR8(WR8_CS_SEQCTL_VAL, 0xFBFE03)

DECL_RD8(RD8_FA_TEST, 0xFA7FFF)
DECL_RD8(RD8_FB_TEST, 0xFB7FFF)
DECL_RD8(RD8_FF_TEST, 0xFF7FFF)
DECL_WR8(WR8_FA_TEST, 0xFA7FFF)
DECL_WR8(WR8_FB_TEST, 0xFB7FFF)
DECL_WR8(WR8_FF_TEST, 0xFF7FFF)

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


int16_t char_new_y, char_new_x;
uint8_t charspr_ix, charspr_offs;
uint16_t framectr;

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

uint8_t char_keyspressed;
uint8_t char_facing;
uint8_t joy = 0;						//disabled
uint8_t joystick_facing;
uint8_t char_mask_tmp;

uint8_t tmp_ix, tmp_iy;

const uint8_t keys[] = { 
	0xE8, // ?
	0xC2, // X
	0xC8, // *
	0xE1, // Z 
	0xC5  // J
};

void char_init() {
	charspr_ix = 0;
	charspr_offs = 0;
	char_facing = 0;
	char_x = X_START;
	char_y = Y_START;
}



#define SPEED_X 2
#define SPEED_Y 3

#define REDUCE_DX {if (dx>1) dx=1; else if (dx<-1) dx=-1; else dx = 0;}
#define REDUCE_DY {if (dy>1) dy=1; else if (dy<-1) dy=-1; else dx = 0;}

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



void char_move(void) {

	uint8_t ret = 0;
	int8_t dx = 0;
	int8_t dy = 0;
	uint8_t obX, obY;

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
		dx = adval8(1);
		if (dx > 0)
			dx--;
		else if (dx < 0)
			dx++;
		dy = adval8(2);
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
	


	if (char_keyspressed & KEY_RT)
		dx = SPEED_X;
	else if (char_keyspressed & KEY_LT)
		dx = -SPEED_X;

	if (char_keyspressed & KEY_DN)
		dy = SPEED_Y;
	else if (char_keyspressed & KEY_UP)
		dy = -SPEED_Y;

	if (dx || dy) {
		char_new_y = char_y + dy;
		char_new_x = char_x + dx;

		if (!colcheck_at(char_x, char_y, char_new_x, char_new_y))
			goto donemove;


		REDUCE_DX
		REDUCE_DY

		if (dx & !dy) {
			char_new_x = char_x + dx;
			char_new_y = char_y + dx;
			if (!colcheck_at(char_x, char_y, char_new_x, char_new_y))
				goto donemove;
			char_new_y = char_y - dx;
			if (!colcheck_at(char_x, char_y, char_new_x, char_new_y))
				goto donemove;			
		} else if (dy & !dx) {
			char_new_y = char_y + dy;
			char_new_x = char_x + dy;
			if (!colcheck_at(char_x, char_y, char_new_x, char_new_y))
				goto donemove;
			char_new_x = char_x - dy;
			if (!colcheck_at(char_x, char_y, char_new_x, char_new_y))
				goto donemove;			
		}


		if (dx && dy)
		{
			//try slower in same direction
			char_new_x = char_x + dx;
			char_new_y = char_y + dy;
			if (!colcheck_at(char_x, char_y, char_new_x, char_new_y))
				goto donemove;

			if (char_facing & (KEY_UP | KEY_DN))
			{
				char_new_x = char_x;
				char_new_y = char_y + dy;
				if (!colcheck_at(char_x, char_y, char_new_x, char_new_y))
					goto donemove;

				char_new_x = char_x + dx;
				char_new_y = char_y;
				if (!colcheck_at(char_x, char_y, char_new_x, char_new_y))
					goto donemove;
			}
			else
			{
				char_new_x = char_x + dx;
				char_new_y = char_y;
				if (!colcheck_at(char_x, char_y, char_new_x, char_new_y))
					goto donemove;
				
				char_new_x = char_x;
				char_new_y = char_y + dy;
				if (!colcheck_at(char_x, char_y, char_new_x, char_new_y))
					goto donemove;
			}



		} else if (dx || dy) {
			char_new_x = char_x + dx;
			char_new_y = char_y + dy;
			if (!colcheck_at(char_x, char_y, char_new_x, char_new_y))
				goto donemove;
		}


		charspr_ix=0;
		goto nomove;
donemove:

		if (room_exit)
			return;

		char_x = char_new_x;
		char_y = char_new_y;	

		charspr_ix++;
		charspr_ix&=0xF;

nomove:
		if (char_x > ROOM_SZ_X*TILE_X_SZ)
		{
			char_x -= ROOM_SZ_X * TILE_X_SZ;
			set_offset(tile_off_x + ROOM_SZ_X, tile_off_y);
			room_exit = 1;
			return;
		}
		else if (char_x < -TILE_X_SZ)
		{
			char_x += ROOM_SZ_X * TILE_X_SZ;
			set_offset(tile_off_x - ROOM_SZ_X, tile_off_y);
			room_exit = 1;
			return;
		}
		else if (char_y > ROOM_SZ_Y*TILE_Y_SZ)
		{
			char_y -= ROOM_SZ_Y * TILE_Y_SZ;
			set_offset(tile_off_x, tile_off_y + ROOM_SZ_Y);
			room_exit = 1;
			return;
		}
		else if (char_y < -TILE_Y_SZ)
		{
			char_y += ROOM_SZ_Y * TILE_Y_SZ;
			set_offset(tile_off_x, tile_off_y - ROOM_SZ_Y);
			room_exit = 1;
			return;
		}
	} else {
		charspr_ix=0;
	}

}

uint8_t prev_cfs_to;

uint8_t dblbuf_enable;
uint8_t dblbuf_flag;

void scr_flip() {
	if (!dblbuf_enable) {
		dblbuf_flag = 0;
		WR8_CS_BLIT_ADDR_C_BANK((uint32_t)DMA_SCR_SHADOW >> 16);
		dma_copy_block(1, (void *)(((uint32_t)DMA_SCR_SHADOW)+0x3000), (void *)0xFF3000,0x5000);
	}
	else if (dblbuf_flag == 0) {
		dblbuf_flag = 1;
		WR8_CS_BLIT_ADDR_C_BANK(0xFB);
		WR8_CS_SEQCTL_IX(2);	
		WR8_CS_SEQCTL_VAL(0);	
	} else {
		dblbuf_flag = 0;
		WR8_CS_BLIT_ADDR_C_BANK(0xFA);
		WR8_CS_SEQCTL_IX(2);	
		WR8_CS_SEQCTL_VAL(1);			
	}
}

BOOL room_exit_next = FALSE;

int main(void) {


	setvbuf(stdout, NULL, _IONBF, 0);

	xos_wrch(22);
	xos_wrch(2);

	room_exit = 0;
	room_exit_next = 0;

	set_map(&home_def);
	set_offset(0,0);

	dblbuf_enable = dblbuf_detect();
	dblbuf_flag = 0;
	scr_flip();

	spr_init();

	// draw background
	draw_map(map_ptr_offset);
	draw_front_nosave(0x02);
	// draw background on 2nd buffer
	scr_flip();
	draw_map(map_ptr_offset);
	draw_front_nosave(0x02);

	char_init();

	// clear restore
	spr_restore_init();

	while (1) {
		wait_vsync();
		scr_flip();


		spr_restore(dblbuf_flag);

		if (room_exit || room_exit_next)
		{
			// re draw background
			draw_map(map_ptr_offset);
			draw_front_nosave(0x02);

			room_exit_next = room_exit && dblbuf_enable;
			room_exit = 0;
		}

		spr_save_start(dblbuf_flag);


		char_move();

		charac_spr_plot_start();
		charac_spr_plot(char_x, char_y, 16);
		charac_spr_plot(char_x, char_y, charspr_offs + (charspr_ix >> 2));

		draw_front(0x01);

		spr_save_end(dblbuf_flag);

		framectr++;
	}
}



