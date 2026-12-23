#ifndef __GAME_STATE_H__
#define __GAME_STATE_H__

#include <stdint.h>

extern uint16_t gamestate_flags[];
extern BOOL gamestate_get_flag(uint16_t index);
extern void gamestate_set_flag(uint16_t index, BOOL value);

#endif