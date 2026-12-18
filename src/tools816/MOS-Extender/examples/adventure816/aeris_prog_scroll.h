#ifndef __AERIS_PROG_SCROLL_H__
#define __AERIS_PROG_SCROLL_H__

/* Wait, with interrupts off, until Aeris flags the end of the scoreboard
   (blanking after line 288), then set up the next frame:
     screen_addr  main area start address (3000-7FFF)
     s            fine scroll 0..7
     nula_x       NuLA horizontal scroll 0..7 for the main area
     disp_bank    HDMI display bank 0/1 to show, or <0 to leave it */
extern void aeris_scroll_waitvsync(uint16_t screen_addr, uint16_t s,
				   uint16_t nula_x, int16_t disp_bank);

extern uint8_t aeris_prog_scroll[];

#endif
