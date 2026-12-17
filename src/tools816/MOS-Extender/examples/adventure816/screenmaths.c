#include "screenmaths.h"


uint16_t screen_base;

uint16_t XY_to_dma_scr_adr16(int16_t x, int16_t y) {

	uint16_t p2 = (y & 7) | ((uint16_t)(y & 0xFFF8) * 0x50);
	p2 = screen_base + 64 + p2 + ((uint16_t)(x & 0xFFFE) * 4);
	if (p2 >= 0x8000)
		p2 = p2 - 0x5000;
	return p2;

}