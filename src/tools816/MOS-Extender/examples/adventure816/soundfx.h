#ifndef __SOUNDFX_H__
#define __SOUNDFX_H__

extern void sfx_init(void);
extern void sfx_update50Hz(void);
extern void sfx_play(const uint8_t *data);

extern uint8_t sfx_bell_data[];

#endif
