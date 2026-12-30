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

#include <stddef.h>
#include <stdint.h>

#include "hardware816.h"
#include "adv_globals.h"
#include "screenmaths.h"
#include "sprite.h"
#include "mapdef.h"
#include "dma.h"
#include "regs.h"
#include "game_state.h"
#include "soundfx.h"

const mapdef_t *map_cur = NULL;
uint8_t *map_ptr = (uint8_t *)tilemap;
uint8_t *map_ptr_offset;
uint8_t map_width;
uint8_t map_height;
int16_t map_width_px;
int16_t map_height_px;
uint16_t map_layer_size;
int16_t tile_off_x;
int16_t tile_off_y;
uint8_t tilemap[TILE_MAP_SZ];
int16_t scroll_off_x;
int16_t scroll_off_y;

BOOL teleported = FALSE;
BOOL patched = FALSE;
BOOL patched_prev = FALSE;

int16_t char_y, char_x;



void set_map(const mapdef_t *map);
void set_offset(BOOL force, int16_t x, int16_t y);
void apply_patches(void);

uint8_t get_tile_at(uint8_t layer, int8_t x, int8_t y) {
	int16_t xx = x;
	int16_t yy = y;
	
	if (xx < 0 || xx >= map_width)
		return 0;
	if (yy < 0 || yy >= map_height)
		return 0;
	return *(uint8_t *)(map_ptr + (y * map_width) + x + (layer * map_height * map_width));
}

void set_tile_at(uint8_t layer, int8_t x, int8_t y, uint8_t v) {
	int16_t xx = x;
	int16_t yy = y;
	
	if (xx < 0 || xx >= map_width)
		return;
	if (yy < 0 || yy >= map_height)
		return;
	*(uint8_t *)(map_ptr + (y * map_width) + x + (layer * map_height * map_width)) = v;
}

uint8_t getbltcon() {
	return RD8_CS_BLIT_BLITCON();
}


// calculate address of front tile sprite #A in addresses A/B
void front_spr_addr(uint8_t tileno)
{
	uint16_t a;

	WR8_CS_BLIT_ADDR_B_BANK(((uint32_t)DMA_FRONT_SPR) >> 16);
	WR8_CS_BLIT_ADDR_A_BANK(((uint32_t)DMA_FRONT_SPR) >> 16);

	a = ((uint16_t)FRONT_SPR_SZ)*((uint16_t)tileno);
	WR16_CS_BLIT_ADDR_B(a);
	a+= FRONT_SPR_MO; 
	WR16_CS_BLIT_ADDR_A(a);
	//Assume all tiles in single bank

}

// calculate address of front tile sprite #A in addresses A/B
void coll_spr_addr(uint8_t tileno)
{
	uint16_t a = ((uint16_t)COLL_SPR_SZ)*((uint16_t)tileno);
	WR16_CS_BLIT_ADDR_B(a);
	a+= FRONT_SPR_MO;
	WR16_CS_BLIT_ADDR_A(a);
	//Assume all tiles in single bank
	WR8_CS_BLIT_ADDR_B_BANK(((uint32_t)DMA_COLL_SPR) >> 16);
	WR8_CS_BLIT_ADDR_A_BANK(((uint32_t)DMA_COLL_SPR) >> 16);

}


static BOOL tile_above;
static uint8_t *tile_ptr;	//pointer to current "front" tile
static uint8_t *coll_ptr;	//pointer to current "front" tile
static uint8_t j, i;
static uint16_t scr_addr16;
static uint8_t tileno;
static uint8_t coll;


//NOTE: this expects C/D stride to have already been setup for the screen width
void draw_book(uint8_t *p, uint16_t scr, int16_t w, int16_t h) {

	uint8_t cols, rows;

	WR8_CS_BLIT_SHIFT_A(0);
	WR8_CS_BLIT_SHIFT_B(0);
	WR8_CS_BLIT_MASK_FIRST(0xFF);
	WR8_CS_BLIT_MASK_LAST(0xFF);

	WR16_CS_BLIT_STRIDE_A(TILE_X_SZ >> 3);	
	WR16_CS_BLIT_STRIDE_B(TILE_X_SZ >> 1);
	
	
	for (rows = h; rows; rows--) 
	{
		uint16_t scro = scr;
		for (cols = w; cols; cols--) {
			uint8_t t = *p++;
			if (t) {
				front_spr_addr(t-1);
				spr_plot((TILE_X_SZ>>1)-1, TILE_Y_SZ-1, BLITCON_EXEC_A + BLITCON_EXEC_B + BLITCON_EXEC_C + BLITCON_EXEC_D , scr);
			}
			SCRINC(scr, TILE_SCR_ADDR_STRIDE_X);
		}
		scr = scro;
		SCRINC(scr, SCREEN_D_STRIDE * 3);
	}
}

//NOTE: this expects C/D stride to have already been setup for the screen width
void draw_front_nosave(uint8_t flags) {

	scr_addr16 = XY_to_dma_scr_adr16(TILE_X_SZ,0);

	WR8_CS_BLIT_SHIFT_A(0);
	WR8_CS_BLIT_SHIFT_B(0);
	WR8_CS_BLIT_MASK_FIRST(0xFF);
	WR8_CS_BLIT_MASK_LAST(0xFF);

	WR16_CS_BLIT_STRIDE_A(TILE_X_SZ >> 3);	
	WR16_CS_BLIT_STRIDE_B(TILE_X_SZ >> 1);

	tile_ptr = (uint8_t *)(map_ptr_offset + map_layer_size);
	coll_ptr = tile_ptr + map_layer_size;

	j = ROOM_SZ_Y;
	do {
		i = ROOM_SZ_X;
		do {
			tileno = *tile_ptr++;
			coll = *coll_ptr++;
			tile_above = coll & COLOBJ_FLAG_ABOVE;
			if (tileno 
				&& 
				(	tile_above && (flags & 0x01)
				||	!tile_above && (flags & 0x02)
				)) {
				front_spr_addr(tileno-1);
				spr_plot((TILE_X_SZ>>1)-1, TILE_Y_SZ-1, BLITCON_EXEC_A + BLITCON_EXEC_B + BLITCON_EXEC_C + BLITCON_EXEC_D , scr_addr16);
			}

			SCRINC(scr_addr16, TILE_SCR_ADDR_STRIDE_X);
		} while (--i);

		tile_ptr += (map_width-ROOM_SZ_X);
		coll_ptr += (map_width-ROOM_SZ_X);
		SCRINC(scr_addr16, TILE_SCR_ADDR_STRIDE_Y);

	} while (--j);	
}

void draw_front_nosave_col(uint8_t flags, uint8_t col) {

	scr_addr16 = XY_to_dma_scr_adr16(TILE_X_SZ+TILE_X_SZ * (uint16_t)col , 0);

	WR8_CS_BLIT_SHIFT_A(0);
	WR8_CS_BLIT_SHIFT_B(0);
	WR8_CS_BLIT_MASK_FIRST(0xFF);
	WR8_CS_BLIT_MASK_LAST(0xFF);

	WR16_CS_BLIT_STRIDE_A(TILE_X_SZ >> 3);	
	WR16_CS_BLIT_STRIDE_B(TILE_X_SZ >> 1);

	tile_ptr = (uint8_t *)(map_ptr_offset + map_layer_size) + col;
	coll_ptr = tile_ptr + map_layer_size;

	j = ROOM_SZ_Y;
	do {
		tileno = *tile_ptr;
		coll = *coll_ptr;
		tile_above = coll & COLOBJ_FLAG_ABOVE;
		if (tileno 
			&& 
			(	tile_above && (flags & 0x01)
			||	!tile_above && (flags & 0x02)
			)) {
			front_spr_addr(tileno-1);
			spr_plot((TILE_X_SZ>>1)-1, TILE_Y_SZ-1, BLITCON_EXEC_A + BLITCON_EXEC_B + BLITCON_EXEC_C + BLITCON_EXEC_D , scr_addr16);
		}

		tile_ptr += (map_width);
		coll_ptr += (map_width);
		SCRINC(scr_addr16, SCREEN_D_STRIDE * 3);

	} while (--j);	
}

void draw_front_nosave_row(uint8_t flags, uint8_t row) {

	scr_addr16 = XY_to_dma_scr_adr16(TILE_X_SZ, TILE_Y_SZ * (uint16_t)row);

	WR8_CS_BLIT_SHIFT_A(0);
	WR8_CS_BLIT_SHIFT_B(0);
	WR8_CS_BLIT_MASK_FIRST(0xFF);
	WR8_CS_BLIT_MASK_LAST(0xFF);

	WR16_CS_BLIT_STRIDE_A(TILE_X_SZ >> 3);	
	WR16_CS_BLIT_STRIDE_B(TILE_X_SZ >> 1);

	tile_ptr = (uint8_t *)(map_ptr_offset + map_layer_size) + row * map_width;
	coll_ptr = tile_ptr + map_layer_size;

	j = ROOM_SZ_X;
	do {
		tileno = *tile_ptr++;
		coll = *coll_ptr++;
		tile_above = coll & COLOBJ_FLAG_ABOVE;
		if (tileno 
			&& 
			(	tile_above && (flags & 0x01)
			||	!tile_above && (flags & 0x02)
			)) {
			front_spr_addr(tileno-1);
			spr_plot((TILE_X_SZ>>1)-1, TILE_Y_SZ-1, BLITCON_EXEC_A + BLITCON_EXEC_B + BLITCON_EXEC_C + BLITCON_EXEC_D , scr_addr16);
		}

		SCRINC(scr_addr16, 64);

	} while (--j);	
}

void draw_front(uint8_t flags) {
	// specialised sprite plot - no bounds checking, all x are even

	scr_addr16 = XY_to_dma_scr_adr16(TILE_X_SZ,0);

	WR8_CS_BLIT_SHIFT_A(0);
	WR8_CS_BLIT_SHIFT_B(0);
	WR8_CS_BLIT_MASK_FIRST(0xFF);
	WR8_CS_BLIT_MASK_LAST(0xFF);

	WR16_CS_BLIT_STRIDE_A(TILE_X_SZ >> 3);
	WR16_CS_BLIT_STRIDE_B(TILE_X_SZ >> 1);

	tile_ptr = (char *)(map_ptr_offset + map_layer_size);
	coll_ptr = tile_ptr + map_layer_size;

	j = ROOM_SZ_Y;
	do {
		i = ROOM_SZ_X;
		do {
			tileno = *tile_ptr++;
			coll = *coll_ptr++;
			tile_above = coll & COLOBJ_FLAG_ABOVE;
			if (tileno 
				&& 
				(	tile_above && (flags & 0x01)
				||	!tile_above && (flags & 0x02)
				)) {

				front_spr_addr(tileno-1);
				spr_save_and_plot((TILE_X_SZ>>1)-1, TILE_Y_SZ-1, BLITCON_EXEC_A + BLITCON_EXEC_B + BLITCON_EXEC_C + BLITCON_EXEC_D + BLITCON_EXEC_E, scr_addr16);
			}
			SCRINC(scr_addr16, TILE_SCR_ADDR_STRIDE_X);
		} while (--i);

		tile_ptr += (map_width-ROOM_SZ_X);
		coll_ptr += (map_width-ROOM_SZ_X);		
		SCRINC(scr_addr16, TILE_SCR_ADDR_STRIDE_Y);

	} while (--j);
}


void draw_front_collide(uint8_t x, uint8_t y, uint8_t tileno, uint8_t colourB) {

	x = x - tile_off_x;
	y = y - tile_off_y;

 	if (x >= 0 && x < ROOM_SZ_X && y >= 0 && y < ROOM_SZ_Y) {
		scr_addr16 = XY_to_dma_scr_adr16(TILE_X_SZ + x * TILE_X_SZ, y * TILE_Y_SZ);
		WR8_CS_BLIT_SHIFT_A(0);
		WR8_CS_BLIT_SHIFT_B(0);
		WR8_CS_BLIT_MASK_FIRST(0xFF);
		WR8_CS_BLIT_MASK_LAST(0xFF);

		WR16_CS_BLIT_STRIDE_A(TILE_X_SZ >> 3);
		WR8_CS_BLIT_DATA_B(colourB);

		coll_spr_addr(tileno-1);
		spr_save_and_plot((TILE_X_SZ>>1)-1, TILE_Y_SZ-1, BLITCON_EXEC_A + BLITCON_EXEC_C + BLITCON_EXEC_D + BLITCON_EXEC_E, scr_addr16);
	}
}


// debug: set to highlight the colliding tile found by the next colcheck_at
// call only (the first probe of a move, not every nudge probe)
uint8_t colcheck_hilite;

uint8_t colcheck(
	uint8_t charspr_ix, 
	int8_t x, 
	int8_t y, 
	int8_t offsx, 
	int8_t offsy,
	BOOL do_trigger
	) {

	coll = get_tile_at(LAYER_COLL,x,y) & COLOBJ_NOFLAGS;	
	if (coll) {


//		uint16_t ch_addr = ((uint16_t)DMA_CHARAC_SPR) + ((uint16_t)charspr_ix*(uint16_t)CHARAC_SPR_SZ) + CHARAC_SPR_MO; // address of character mask
		uint16_t ch_addr = ((uint16_t)((uint32_t)DMA_CHARAC_SPR & 0xFFFF)) + ((uint16_t)16*(uint16_t)CHARAC_SPR_SZ) + CHARAC_SPR_MO; // address of character mask
		uint16_t coll_addr = ((uint16_t)((uint32_t)DMA_COLL_SPR & 0xFFFF)) + ((uint16_t)COLL_SPR_SZ*((uint16_t)coll-1)) + COLL_SPR_MO;
		uint8_t h = COL_Y_MAX;
		uint8_t bw = COLL_SPR_MASK_BYTES_PER_LINE;
		uint8_t shiftA = 0;
		uint8_t shiftB = 0;
		uint8_t mask_first = 0xFF;
		uint8_t mask_last = 0xFF;

		while (offsy > 0) {

			coll_addr += COLL_SPR_MASK_BYTES_PER_LINE;

			h--;
			if (h == 0)
				return 0;
			offsy--;
		}
//ASSUME: tile and character same height!
		while (offsy < 0) {
			ch_addr += COLL_SPR_MASK_BYTES_PER_LINE;
			h--;
			if (h == 0)
				return 0;
			offsy++;			
		}

		while (offsx >= 8) {
			coll_addr++;
			bw--;			
			if (bw == 0)
				return 0;
			offsx-=8;
		}

		while (offsx <= -8) {
			ch_addr++;
			bw--;			
			if (bw == 0)
				return 0;
			offsx+=8;
		}

		if (offsx > 0)
		{
			mask_first = 0xFF >> offsx;
			mask_last = 0xFF;
			shiftA = offsx;
		} 
		else if (offsx < 0)
		{			
			mask_first = 0xFF >> -offsx;
			mask_last = 0xFF;
			shiftB = -offsx;
		}

		WR8_CS_BLIT_SHIFT_A(shiftA);
		WR8_CS_BLIT_SHIFT_B(shiftB);  
		WR8_CS_BLIT_MASK_FIRST(mask_first);
		WR8_CS_BLIT_MASK_LAST(mask_last);


		WR8_CS_BLIT_ADDR_A_BANK((uint32_t)DMA_CHARAC_SPR >> 16);
		WR16_CS_BLIT_ADDR_A(ch_addr);

		WR8_CS_BLIT_ADDR_B_BANK((uint32_t)DMA_COLL_SPR >> 16);
		WR16_CS_BLIT_ADDR_B(coll_addr);

		WR8_CS_BLIT_WIDTH(bw-1);
		WR16_CS_BLIT_STRIDE_A(COLL_SPR_MASK_BYTES_PER_LINE);
		WR16_CS_BLIT_STRIDE_B(COLL_SPR_MASK_BYTES_PER_LINE);
		WR8_CS_BLIT_HEIGHT(h-1);

		WR8_CS_BLIT_FUNCGEN(0xC0); //A&B
		WR8_CS_BLIT_BLITCON(BLITCON_EXEC_A | BLITCON_EXEC_B);
		WR8_CS_BLIT_BLITCON(BLITCON_ACT_ACT + BLITCON_ACT_MODE_1BBP + BLITCON_ACT_COLLIDE);
		// the CPU is halted until the blit is done, so B's shift can go
		// back to 0 here: everything else assumes SHIFT_B = 0
		WR8_CS_BLIT_SHIFT_B(0);

		//check result -- bodge using a function to get round ca65's lack of volatile
		if (getbltcon() & BLITCON_ACT_COLLIDE)
			return 0;

		//we had a collision - check to see if there's a teleport on this square - if there
		//is do its thing
		
		const mapdef_trigger_base_t * const *list = map_cur->triggers;
		const mapdef_trigger_base_t * trig;

		if (list) {
			while ((trig = *list++) != NULL) {
				const mapdef_trigger_teleport_t *tele = (const mapdef_trigger_teleport_t *)trig;
				const mapdef_trigger_flag_t *flag = (const mapdef_trigger_flag_t *)trig;

				if (x >= trig->rect.topleft.x && y >= trig->rect.topleft.y && x < trig->rect.topleft.x + trig->rect.size.w && y < trig->rect.topleft.y + trig->rect.size.h) {
					if (do_trigger)
					{
						switch (trig->trigger_type) {
							case TRIGTYPE_TELEPORT:
								set_map(tele->map);
								char_x = TILE_X_SZ * tele->dest.x;
								char_y = TILE_Y_SZ * tele->dest.y;
								set_offset(TRUE, char_x, char_y);
								teleported = 1;
								return 0;
								break;
							case TRIGTYPE_SET:
								if (!gamestate_get_flag(flag->flag)) {
									gamestate_set_flag(flag->flag, TRUE);
									apply_patches();
									patched = TRUE;
									sfx_play(sfx_bell_data);
								}
								break;
						}
					}
					if (!trig->collide)
						coll = 0;
				}


			}
		}

//
//		// tiles off the room (negative or past the edge) aren't on screen
//		if (colcheck_hilite)
//			draw_front_collide(x,y,coll,0xF0);

		return coll;
	} else 
		return 0;
}

//new_x, new_y: character position in pixels relative to the map's top left
//(can be negative near the left/top edge)
static uint16_t colcheck_tiles(int16_t new_x, int16_t new_y, BOOL do_trigger)
{
	//check for collision with tiles
	uint8_t col;
	// tile and offset into it, rounded down (C division rounds towards 0,
	// which for -3 would give tile 0 offset -3 rather than tile -1 offset 13)
	int8_t x = new_x / TILE_X_SZ;
	int8_t y = new_y / TILE_Y_SZ;
	int8_t xx = new_x % TILE_X_SZ;
	int8_t yy = new_y % TILE_Y_SZ;

	if (xx < 0) {
		xx += TILE_X_SZ;
		x--;
	}
	if (yy < 0) {
		yy += TILE_Y_SZ;
		y--;
	}
	
	col = colcheck(CHARAC_COL,x,y,xx,yy,do_trigger);
	if (col || teleported)
		return col;
	if (xx) {
		col = colcheck(CHARAC_COL,x+1,y,xx-TILE_X_SZ,yy, do_trigger);
		if (col || teleported)
			return col;
		if (yy) {
			col = colcheck(CHARAC_COL,x+1,y+1,xx-TILE_X_SZ,yy-TILE_Y_SZ, do_trigger);
			if (col || teleported)
				return col;
		}
	}
	if (yy) {
		col = colcheck(CHARAC_COL,x,y+1,xx,yy-TILE_Y_SZ, do_trigger);
		if (col || teleported)
			return col;
	}
	return 0;
}

uint16_t colcheck_at(int16_t new_x, int16_t new_y, BOOL do_trigger)
{
	uint16_t col = colcheck_tiles(new_x, new_y, do_trigger);
	colcheck_hilite = 0;
	return col;
}


void apply_patches(void) {

	const mapdef_patch_t * const *list = map_cur->patches;
	const mapdef_patch_t *patch;

	if (!list) return;

	while ((patch = *list++) != NULL) {
		if (gamestate_get_flag(patch->flag)) {			
			for (int l = 0; l < 3; l++) {
				for (int y = patch->rect.topleft.y; y < patch->rect.topleft.y + patch->rect.size.h; y++) {			
					for (int x = patch->rect.topleft.x; x < patch->rect.topleft.x + patch->rect.size.w; x++) {
						set_tile_at(l, x, y, get_tile_at(l+3, x, y));
					}
				}
			}
		}
	}
}

void set_map(const mapdef_t *map) {

	map_cur = map;
	map_width = map->size.w;
	map_width_px = ((int16_t)map_width) * TILE_X_SZ;
	map_height = map->size.h;
	map_height_px = ((int16_t)map_height) * TILE_Y_SZ;
	map_layer_size = map_width * map_height;

	//get map from DMA to tiles buffer
	dma_copy_block(1,(void *)((uint32_t)DMA_TILE_MAP + (uint32_t)map->binary_offs), tilemap, 6*map_layer_size);

	apply_patches();
}



void set_offset(BOOL force, int16_t x, int16_t y) {


	int16_t new_tile_off_x = (x / TILE_X_SZ) - (ROOM_SZ_X/2);
	int16_t new_tile_off_y = (y / TILE_Y_SZ) - (ROOM_SZ_Y/2);

	scroll_off_x = x % TILE_X_SZ;
	if (new_tile_off_x + (ROOM_SZ_X - 1) >= map_width)
	{
		new_tile_off_x = map_width - (ROOM_SZ_X - 1);
		scroll_off_x = 0;
	}	
	if (new_tile_off_x < 0)
	{
		new_tile_off_x = 0;
		scroll_off_x = 0;
	} 	

	scroll_off_y = y % TILE_Y_SZ;
	if (new_tile_off_y + (ROOM_SZ_Y - 1) >= map_height)
	{
		new_tile_off_y = map_height - (ROOM_SZ_Y - 1);
		scroll_off_y = 0;
	}
	
	if (new_tile_off_y < 0){
		new_tile_off_y = 0;
		scroll_off_y = 0;
	} 

	if (force || new_tile_off_x != tile_off_x || new_tile_off_y != tile_off_y) {

		tile_off_x = new_tile_off_x;
		tile_off_y = new_tile_off_y;

		map_ptr_offset = (uint8_t *)((uint32_t)map_ptr + (uint16_t)tile_off_x + (map_width*(uint16_t)tile_off_y));		
	}


	
}



