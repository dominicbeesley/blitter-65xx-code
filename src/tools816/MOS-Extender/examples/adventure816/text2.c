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

#include "oslib-ext.h"
#include "adv_globals.h"
#include "hardware816.h"
#include "types.h"
#include "fontsizes.h"
#include "screenmaths.h"
#include <stdint.h>

#include "regs.h"


uint16_t cursor_a;
uint16_t cursor_x;
uint16_t cursor_y;
uint16_t window_x;
uint16_t window_y;
uint16_t window_w;
uint16_t window_h;

void t2_setcursor(uint16_t x, uint16_t y) {
	cursor_x = x;
	cursor_y = y;
	cursor_a = XY_to_dma_scr_adr16(x + window_x, y + window_y);	
}


void t2_setwindow(uint16_t x, uint16_t y, uint16_t w, uint16_t h) {
	window_x = x;
	window_y = y;
	window_w = w;
	window_h = h;
	t2_setcursor(0,0);
}


void t2_plot_char(char c) {

	if (c < 32 || c >= 127)
		return;

	uint16_t cw = fontsizes[c - 32];
	if (cursor_x + cw > window_w)
	{
		t2_setcursor(0, cursor_y+8);
	}

	if (cursor_y > window_h) {
		//TODO: scroll window...
	}

	WR8_CS_BLIT_WIDTH(4-1+(cursor_x & 1));
	WR8_CS_BLIT_HEIGHT(8-1);
	WR8_CS_BLIT_SHIFT_A(cursor_x & 1);
	WR8_CS_BLIT_MASK_FIRST((cursor_x & 1)?0x7F:0xFF);
	WR8_CS_BLIT_MASK_LAST((cursor_x & 1)?0xFE:0xFF);
	WR16_CS_BLIT_ADDR_C(cursor_a);
	WR16_CS_BLIT_STRIDE_D(SCREEN_D_STRIDE);
	WR16_CS_BLIT_STRIDE_A(1);
	WR16_CS_BLIT_STRIDE_B(4);

	// TODO: FONT data bodge - how to find the physical address of MOS rom
	WR8_CS_BLIT_ADDR_A_BANK((uint32_t)DMA_FONT_SPR >> 16);			
	WR8_CS_BLIT_ADDR_B_BANK((uint32_t)DMA_FONT_SPR >> 16);			
	WR16_CS_BLIT_ADDR_A((uint32_t)DMA_FONT_SPR + ((unsigned)(c-32)*0x28)+0x20);
	WR16_CS_BLIT_ADDR_B((uint32_t)DMA_FONT_SPR + ((unsigned)(c-32)*0x28));
	WR8_CS_BLIT_FUNCGEN(0xCA); // just plot data B through A, C and not A
	WR8_CS_BLIT_BLITCON(BLITCON_EXEC_A | BLITCON_EXEC_B | BLITCON_EXEC_C | BLITCON_EXEC_D);
	WR8_CS_BLIT_BLITCON(BLITCON_ACT_ACT | BLITCON_ACT_CELL | BLITCON_ACT_MODE_4BBP | BLITCON_ACT_WRAP);
	//SCRINC(cursor, 4*8);
	cursor_x += cw;
	t2_setcursor(cursor_x, cursor_y);//TODO: do address maths here
}

void t2_plot_cstr(char *p) {
	while (p && *p) {
		t2_plot_char(*p++);
	}
}