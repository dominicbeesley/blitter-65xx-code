	.include "aeris_vasm.inc"
	.include "adv_globals.inc"

; Vertical rupture for the advent816 play area: main scrolling area
; (lines 40-255) and a fixed 3-row scoreboard at SCORE_BASE (264-287).
;
; CPU handshake: Aeris clears the flag (Aeris control register bits 3..0)
; when it restarts at vsync and sets it at LINE_FLAG, once the scoreboard has
; finished. From then until the next frame's WAIT 12 nothing the CPU changes
; is on screen, so aeris_scroll_waitvsync waits for the flag with interrupts
; off, patches the program and clears the flag.
;
; HDMI display bank: Aeris writes it (seq-ctl index 2) in blanking, the main
; area's bank (patched) at WAIT 12 and bank 0 (FA) for the scoreboard after
; line 255. seq-ctl is reached at FF FE02/03

AERIS_CTL         = $FEFEB0            ; Aeris control register (little-endian block)
SEQCTL_IX         = $02                ; FF FE02/03: HDMI seq-ctl index / value
SEQCTL_VAL        = $03
SEQCTL_DISPBANK   = 2                  ; seq-ctl index: display bank (bit 0)

M_ROWS            = 28
M_DISP            = 28
S_ROWS            = 10
S_DISP            = 3
S_VSYNC           = 6

LINE_MAIN_TOP     = 40                 ; first visible line of the main area
LINE_MAIN_END     = LINE_MAIN_TOP+216  ; first line after it (256)
LINE_SCORE        = 264                ; S row 0: first scoreboard line
LINE_FLAG         = LINE_SCORE+24      ; first line after the scoreboard (288)
LINE_RESCUE       = 320                ; never reached in a normal 312-line frame

NULA_BLANK_MAIN   = 9                  ; NuLA left blank (reg 3) for the main area

; Horizontal centring. NuLA blanks the main area's first 9 chars (the blank
; edge does not move with the fine scroll), so its window is chars 9-79,
; centred 4.5 chars right of the scoreboard's 0-79. Moving hsync H_SHIFT
; chars later (R2 up) moves the main picture H_SHIFT chars left. 4.5 can't
; be done with R2: 4 leaves the main area 4 pixels (half a mode 2 pixel)
; right of centre, 5 would leave it 4 pixels left.
;
; Every hsync must stay 128 chars (64 us) after the last, so the line in
; which R2 changes by d chars is made d chars shorter (R0 = 127-d) or longer
; (127+d), as in chronos irq.asm. Line n: R0 = 127-d (its counter wraps
; early). Line n+1, after that wrap: R2 = new, R0 = 127. Both groups wait for
; H_MID (20 us after hsync), which is clear of the wrap and of the hsync
; pulse (8 chars): if Aeris is late, the windows have over 40 us to spare.
H_TOTAL           = 128                ; chars per line (R0+1)
H_SYNC_S          = 98                 ; R2 for the scoreboard (MOS mode 2 value)
H_SHIFT           = 5
H_SYNC_M          = H_SYNC_S+H_SHIFT   ; R2 for the main area
H_MID             = 10                 ; WAIT h position (2 us units)
LINE_HS_MAIN      = 20                 ; hsync to main: lines 20-21 (blank)
LINE_HS_SCORE     = LINE_MAIN_END+2    ; hsync to scoreboard: lines 258-259 (blank)

        .section "text","acrx"

        .a16
        .x16

;; void aeris_scroll_waitvsync(uint16_t screen_addr, uint16_t s,
;;                             uint16_t nula_x, int16_t disp_bank)
;;   screen_addr  main area start address (3000-7FFF)
;;   s            fine scroll 0..7 (R5 = 1+s before, 7-s after the main area)
;;   nula_x       NuLA horizontal scroll 0..7 for the main area
;;   disp_bank    HDMI display bank 0/1 for the main area next frame,
;;                <0 = leave it (the scoreboard always shows bank 0)
;; Args: A, then 4,S / 6,S / 8,S at entry (vbcc pushes each as 16 bits).
		.global _aeris_scroll_waitvsync
_aeris_scroll_waitvsync:
		tax			; X = screen address
		php			; args now at 5,S / 7,S / 9,S
		sei
		sep	#$20
		.a8

		; wait for Aeris to say the scoreboard is done
.wait:		lda	>AERIS_CTL
		and	#$0F
		beq	.wait

		; main area start address / 8 -> R12 (high), R13 (low)
		rep	#$20
		.a16
		txa
		lsr	A
		lsr	A
		lsr	A
		sep	#$20
		.a8
		sta	ae_r13m+3
		xba
		sta	ae_r12m+3

		lda	5,S		; s
		and	#7
		eor	#7
		sta	ae_r5m+3	; R5 = 7-s after the main area
		eor	#7
		inc	A
		sta	ae_r5s+3	; R5 = 1+s before the main area

		lda	7,S		; NuLA h-scroll for the main area
		and	#7
		ora	#$20
		sta	ae_nula_x+2

		lda	10,S		; disp_bank high byte: negative = no switch
		bmi	.nobank
		lda	9,S
		and	#1
		sta	ae_bank_m+2	; main area display bank
.nobank:
		lda	#$80		; clear the flag, keep act
		sta	>AERIS_CTL

		plp			; restores M/X and I
		.a16
		rtl


        	section "DONTMERGE_data.near.aeris_prog_scroll.0","adrw"
	.global _aeris_prog_scroll
_aeris_prog_scroll:
                  AE_MOVE           $E, AERIS_CTL, $80        ; restart: clear the CPU flag (keep act)

                  AE_WAIT           $1FF, $00, 12, 0           ; display is off here; CPU has patched by now
                  AE_MOVE16I        $2, $00, $0830             ; R8: display off (hide M row 0 until LINE_MAIN_TOP)
ae_r5s:           AE_MOVE16I        $2, $00, $0501             ; R5 = 1+s: S adjust, moves M row 0 <==== patched
ae_r12m:          AE_MOVE16I        $2, $00, $0C00 		; M start address  <==== patched
ae_r13m:          AE_MOVE16I        $2, $00, $0D00 		;                  <==== patched
                  AE_MOVE16I        $2, $00, $0600 | M_DISP    ; R6 for M (S row 3 has passed)
                  AE_MOVE16I        $2, $00, $077F             ; R7 = 127: no vsync in M (S vsync has passed)
ae_nula_x:        AE_MOVE           $2, $22, $20               ; NuLA h-scroll for M <==== patched
                  AE_MOVE           $2, $22, $30 | NULA_BLANK_MAIN ; NuLA left blank for M
                  AE_MOVE           $2, SEQCTL_IX, SEQCTL_DISPBANK
ae_bank_m:        AE_MOVE           $2, SEQCTL_VAL, $00        ; HDMI display bank for M <==== patched

                  ; hsync to the main area's position (display is off)
                  AE_WAIT           $1FF, $1F, LINE_HS_MAIN, H_MID
                  AE_MOVE16I        $2, $00, $0000 | (H_TOTAL-1-H_SHIFT) ; R0: this line H_SHIFT chars short
                  AE_WAIT           $1FF, $1F, LINE_HS_MAIN+1, H_MID
                  AE_MOVE16I        $2, $00, $0200 | H_SYNC_M  ; R2: hsync H_SHIFT chars later from now on
                  AE_MOVE16I        $2, $00, $0000 | (H_TOTAL-1) ; R0 back to normal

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
                  AE_MOVE           $2, $22, $20               ; NuLA for S: full h-scroll (display is off)
                  AE_MOVE           $2, $22, $30               ; NuLA for S: no left blank
                  AE_MOVE           $2, SEQCTL_IX, SEQCTL_DISPBANK
                  AE_MOVE           $2, SEQCTL_VAL, $00        ; HDMI display bank 0 (FA) for S

                  ; hsync back to the scoreboard's position (display is off)
                  AE_WAIT           $1FF, $1F, LINE_HS_SCORE, H_MID
                  AE_MOVE16I        $2, $00, $0000 | (H_TOTAL-1+H_SHIFT) ; R0: this line H_SHIFT chars long
                  AE_WAIT           $1FF, $1F, LINE_HS_SCORE+1, H_MID
                  AE_MOVE16I        $2, $00, $0200 | H_SYNC_S  ; R2: hsync back to normal from now on
                  AE_MOVE16I        $2, $00, $0000 | (H_TOTAL-1) ; R0 back to normal

                  AE_WAIT           $1FF, $00, LINE_SCORE-1, 0
                  AE_MOVE16I        $2, $00, $0800             ; R8: display on for the scoreboard
                  AE_MOVE16I        $2, $00, $0400 | (S_ROWS-1) ; R4 for S (M's end is already latched)

                  AE_WAIT           $1FF, $00, LINE_FLAG-1, 0  ; scoreboard finished
                  AE_MOVE           $E, AERIS_CTL, $81        ; flag the CPU (keep act)

                  ; Safety net: a frame without a vsync would leave Aeris here
                  ; for good (it restarts only on vsync). The raster counter
                  ; keeps counting, so put S's values back and its row 6
                  ; gives a vsync again.
                  AE_WAIT           $1FF, $00, LINE_RESCUE, 0
                  AE_MOVE16I        $2, $00, $0400 | (S_ROWS-1)
                  AE_MOVE16I        $2, $00, $0700 | S_VSYNC

ae_end:           AE_WAIT           $1FF, $00, $1FF, 0         ; wait vsync (restarts the program)
                  AE_BRA            ae_end                     ; never run off the end if a vsync is missed
aeris_prog_scroll_end:
