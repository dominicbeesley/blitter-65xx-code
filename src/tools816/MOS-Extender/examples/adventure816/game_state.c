#include "types.h"
#include <stdint.h>
#include "all_maps.h"

uint16_t gamestate_flags[(FLAG_COUNT + 15) / 16];

BOOL gamestate_get_flag(uint16_t index) {
	return gamestate_flags[index >> 4] & (1 << (index & 15));
}
    
void gamestate_set_flag(uint16_t index, BOOL value) {
	uint16_t v = gamestate_flags[index >> 4];
	uint16_t m = 1 << (index & 15);
	if (value) {
		v = v | m;
	} else {
		v = v & ~m;
	}
	gamestate_flags[index >> 4] = v;
}