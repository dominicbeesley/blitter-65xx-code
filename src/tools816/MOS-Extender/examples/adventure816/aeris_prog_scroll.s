

	.include "aeris_vasm.inc"
	.include "adv_globals.inc"


        .section "text","acrx"

        .a16
        .x16

	;;void aeris_prog_update(uint16_t scroll_offs, uint16_t rasteroffs)
		.global _aeris_prog_update
_aeris_prog_update:

		; divide screen address by 8
		lsr	A
		lsr	A
		lsr	A

		sep	#$20
		.a8
		sta	ae_r13m+3
		xba
		sta	ae_r12m+3

		lda	4,S		; raster offset
		eor	#7
		sta	ae_r5m+3
		eor	#7
		inc	A
		sta	ae_r5s+3

		rep	#$20
		.a16
		rtl

M_ROWS            = 28
M_DISP            = 28
S_ROWS            = 10
S_DISP            = 3
S_VSYNC           = 6


LINE_MAIN_TOP     = 40                 ; first visible line of the main area
LINE_MAIN_END     = LINE_MAIN_TOP+216  ; first line after it (256)
LINE_SCORE        = 264                ; S row 0: first scoreboard line


        	section "DONTMERGE_data.near.aeris_prog_scroll.0","adrw"
	.global _aeris_prog_scroll
_aeris_prog_scroll:
                  AE_WAIT           $1FF, $00, 12, 0           ; after vsync: time for the CPU to patch
                  AE_MOVE16I        $2, $00, $0830             ; R8: display off (hide M row 0 until LINE_MAIN_TOP)
ae_r5s:           AE_MOVE16I        $2, $00, $0501             ; R5 = 1+s: S adjust, moves M row 0 <==== patched
ae_r12m:          AE_MOVE16I        $2, $00, $0C00 		; M start address  <==== patched
ae_r13m:          AE_MOVE16I        $2, $00, $0D00 		;                  <==== patched
                  AE_MOVE16I        $2, $00, $0600 | M_DISP    ; R6 for M (S row 3 has passed)
                  AE_MOVE16I        $2, $00, $077F             ; R7 = 127: no vsync in M (S vsync has passed)

                  AE_WAIT           $1FF, $00, LINE_MAIN_TOP-1, 0
                  AE_MOVE16I        $2, $00, $0800             ; R8: display on: fixed top edge
                  AE_MOVE16I        $2, $00, $0400 | (M_ROWS-1) ; R4 for M: after S's end (line 31), before M row 9

                  AE_WAIT           $1FF, $00, 120, 0          ; M row >= 10 for every s
ae_r5m:           AE_MOVE16I        $2, $00, $0507             ; R5 = 7-s: M adjust, keeps S in place <==== patched
                  AE_MOVE16I        $2, $00, $0C00 | ((SCORE_BASE >> 3) >> 8) ; S start address, latched at S row 0
                  AE_MOVE16I        $2, $00, $0D00 | ((SCORE_BASE >> 3) & $FF)
                  AE_MOVE16I        $2, $00, $0600 | S_DISP    ; R6 for S (M is past row 3)
                  AE_MOVE16I        $2, $00, $0700 | S_VSYNC   ; R7 for S (M is past row 6)

                  AE_WAIT           $1FF, $00, LINE_MAIN_END-1, 0
                  AE_MOVE16I        $2, $00, $0830             ; R8: display off: fixed bottom edge

                  AE_WAIT           $1FF, $00, LINE_SCORE-1, 0
                  AE_MOVE16I        $2, $00, $0800             ; R8: display on for the scoreboard
                  AE_MOVE16I        $2, $00, $0400 | (S_ROWS-1) ; R4 for S (M's end is already latched)

ae_end:           AE_WAIT           $1FF, $00, $1FF, 0         ; wait vsync (restarts the program)
                  AE_BRA            ae_end                     ; never run off the end if a vsync is missed
aeris_test_pgm_end:	

