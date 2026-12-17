; MIT License
; 
; Copyright (c) 2026 Dossytronics
; https://github.com/dominicbeesley/blitter-65xx-code
; 
; Permission is hereby granted, free of charge, to any person obtaining a copy
; of this software and associated documentation files (the "Software"), to deal
; in the Software without restriction, including without limitation the rights
; to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
; copies of the Software, and to permit persons to whom the Software is
; furnished to do so, subject to the following conditions:
; 
; The above copyright notice and this permission notice shall be included in all
; copies or substantial portions of the Software.
; 
; THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
; IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
; FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
; AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
; LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
; OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
; SOFTWARE.


; Vertical rupture on Aeris: a smooth-scrolling MODE 2 main area (160 x 216,
; the advent816 play area) above a fixed 3-row scoreboard held in its own
; screen memory at SCORE_ADDR, below the normal 20K screen.
;
; Two CRTC frames per TV frame
; ============================
; Frame M (main): R4=27 (28 rows), R6=28, R7=127 (never: no vsync), R5=7-s
; Frame S (score): R4=9 (10 rows), R6=3, R7=6 (vsync), R5=1+s
; R9=7 throughout. s = 0..7 is the fine scroll, as in test-aeris-firet.
;
; Lines: M 28*8 + (7-s) + S 10*8 + (1+s) = 224 + 80 + 8 = 312, whatever s
; is, so the TV stays locked. M's adjust (7-s) moves the scoreboard down by
; exactly the lines S's adjust (1+s) moved row 0 of M, so the scoreboard
; stays put.
;
; Why not the firetrack short row: here the short row would also be the
; LAST row of frame M. The CRTC decides "end of frame" at the start of the
; last line (C9=R9 and C4=R4), and a 1-line row (s=7: R9=0) would need R9
; changed before its only line starts, i.e. during the row before, which
; then overruns. R5 in both frames needs no R9 writes at all.
;
; Aeris raster | CRTC (frame/row/line) | what happens
; -------------|-----------------------|------------------------------------
;   0          | S 6/0                 | vsync (raster 0 = vsync start)
;  12          | S 7/4                 | R8 off, R5=1+s, M start address,
;              |                       | R6=28, R7=127 (CPU patched by now)
;  32..32+s    | S adjust (1+s lines)  |
;  33+s        | M 0/0                 | M starts (latches M start address)
;  40          | M 0/7-s               | display on (WAIT 39): fixed top edge;
;              |                       | R4=27 (S's end is latched at line 31;
;              |                       | must be in before M row 9 ends)
; 120          | M ~10                 | R5=7-s, S start address,
;              |                       | R6=3, R7=6 (all safe: M row >= 10)
; 255          | M 27/...              | last visible main line (216 lines)
; 256          |                       | R8 off (WAIT 255): fixed bottom edge
; 256+s        | M 27/7                | last line of M (hidden)
; 257+s..263   | M adjust (7-s lines)  |
; 264          | S 0/0                 | display on (WAIT 263), R4=9;
;              |                       | scoreboard 264..287
; 288          | S 3/0                 | R6=3 blanks the rest of S
;
; A write after WAIT n lands in line n after its pixels, so it shows from
; line n+1. The only timing-critical writes are the three R8 edges; each
; goes first in its group.

                  .include "oslib.inc"
                  .include "hardware.inc"
                  .include "mosrom.inc"
                  .include "aeris.inc"


                  .zeropage
zp_vs_ctr:        .res 1
zp_s:             .res 1               ; fine scroll this frame, 0..7
zp_crtc_a:        .res 2               ; main area start address, CRTC units
zp_ptr:           .res 2
zp_ptr2:          .res 2

                  .code

AEPROG_BASE       = $010000

FRAMES_PER_STEP   = 1                  ; vsyncs per scroll step (50 = 1 s stills)

SCROLL_BASE       = $3000              ; main area: the normal MODE 2 ring 3000-7FFF
SCORE_ADDR        = $2880              ; scoreboard: 3 rows below the 20K screen
SCORE_SIZE        = 3*640

M_ROWS            = 28
M_DISP            = 28
S_ROWS            = 10
S_DISP            = 3
S_VSYNC           = 6

LINE_MAIN_TOP     = 40                 ; first visible line of the main area
LINE_MAIN_END     = LINE_MAIN_TOP+216  ; first line after it (256)
LINE_SCORE        = 264                ; S row 0: first scoreboard line

         lda      #$90                 ; *TV 0,1
         ldx      #0
         ldy      #1
         jsr      OSBYTE

         lda      #22
         jsr      OSWRCH
         lda      #2
         jsr      OSWRCH

         ; interlace off
         lda      #8
         sta      sheila_CRTC_IX
         lda      #0
         sta      sheila_CRTC_DAT

         ; cursor off
         lda      #10
         sta      sheila_CRTC_IX
         lda      #$20
         sta      sheila_CRTC_DAT

         ; print the scoreboard on rows 0..2 of the MOS screen, then copy it
         ; down to SCORE_ADDR
         ldx      #<score_text
         ldy      #>score_text
         jsr      print_str

         lda      #<SCROLL_BASE
         sta      zp_ptr
         lda      #>SCROLL_BASE
         sta      zp_ptr+1
         lda      #<SCORE_ADDR
         sta      zp_ptr2
         lda      #>SCORE_ADDR
         sta      zp_ptr2+1
         ldx      #SCORE_SIZE/128
@cp:     ldy      #127
@cpb:    lda      (zp_ptr),Y
         sta      (zp_ptr2),Y
         dey
         bpl      @cpb
         clc
         lda      zp_ptr
         adc      #128
         sta      zp_ptr
         bcc      :+
         inc      zp_ptr+1
:        clc
         lda      zp_ptr2
         adc      #128
         sta      zp_ptr2
         bcc      :+
         inc      zp_ptr2+1
:        dex
         bne      @cp

         ; clear and print the scrolling text (31 lines: no MOS scroll)
         ldx      #<test_data
         ldy      #>test_data
         jsr      print_str


         ; enable jim
         lda      #JIM_DEVNO_BLITTER
         sta      fred_JIM_DEVNO
         sta      zp_mos_jimdevsave
         lda      fred_JIM_DEVNO

         jsr      jimDMACPAGE


         ;aeris setup at $01 0000

         lda      #0
         sta      jim_CS_DMA_SEL
         lda      #$FF
         sta      jim_CS_DMA_SRC_ADDR+2
         lda      #.HIBYTE(aeris_test_pgm)
         sta      jim_CS_DMA_SRC_ADDR+1
         lda      #.LOBYTE(aeris_test_pgm)
         sta      jim_CS_DMA_SRC_ADDR+0
         lda      #^AEPROG_BASE
         sta      jim_CS_DMA_DEST_ADDR+2
         lda      #>AEPROG_BASE
         sta      jim_CS_DMA_DEST_ADDR+1
         lda      #<AEPROG_BASE
         sta      jim_CS_DMA_DEST_ADDR+0
         lda      #.HIBYTE(aeris_test_pgm_end-aeris_test_pgm-1)
         sta      jim_CS_DMA_COUNT+1
         lda      #.LOBYTE(aeris_test_pgm_end-aeris_test_pgm-1)
         sta      jim_CS_DMA_COUNT+0

         lda      #DMACTL_ACT + DMACTL_HALT + DMACTL_STEP_DEST_UP + DMACTL_STEP_SRC_UP
         sta      jim_CS_DMA_CTL


         lda      #^AEPROG_BASE
         sta      jim_CS_AERIS_PROGBASE+2
         lda      #>AEPROG_BASE
         sta      jim_CS_AERIS_PROGBASE+1
         lda      #<AEPROG_BASE
         sta      jim_CS_AERIS_PROGBASE+0

         lda      #$80
         sta      jim_CS_AERIS_CTL

         ; point jim paging regs at program
         lda      #^AEPROG_BASE
         sta      fred_JIM_PAGE_HI
         lda      #>AEPROG_BASE
         sta      fred_JIM_PAGE_LO

B = <AEPROG_BASE

         lda      #<(SCROLL_BASE/8)
         sta      zp_crtc_a
         lda      #>(SCROLL_BASE/8)
         sta      zp_crtc_a+1

         ; From here on only Aeris writes the CRTC: the CPU just patches the
         ; program (no CPU/Aeris race on the FE00 index register)

@mainloop:
         ldy      #FRAMES_PER_STEP
@w2:     ldx      $240
@w:      cpx      $240              ; wait for vsync
         beq      @w
         dey
         bne      @w2

         inc      zp_vs_ctr

         lda      zp_vs_ctr
         and      #7
         eor      #7
         sta      zp_s                                          ; s = 7..0, counting down

         clc
         adc      #1
         sta      JIM+<(B+ae_r5s+3-aeris_test_pgm)              ; <--- R5 for S = 1+s

         lda      #7
         sec
         sbc      zp_s
         sta      JIM+<(B+ae_r5m+3-aeris_test_pgm)              ; <--- R5 for M = 7-s

         lda      zp_s
         cmp      #7
         bne      @sa
         ; s wrapped 0->7: row 0 moves 7 lines down, so move the start up a row
         clc
         lda      #80
         adc      zp_crtc_a
         sta      zp_crtc_a
         lda      #0
         adc      zp_crtc_a+1
         cmp      #$10
         bcc      @s1
         sbc      #$A                                           ; wrap 8000 -> 3000
@s1:     sta      zp_crtc_a+1
@sa:
         lda      zp_crtc_a+1
         sta      JIM+<(B+ae_r12m+3-aeris_test_pgm)             ; <--- M start address
         lda      zp_crtc_a
         sta      JIM+<(B+ae_r13m+3-aeris_test_pgm)
         jmp      @mainloop


; print a zero-terminated string at YX with OSWRCH
print_str:
         stx      zp_ptr
         sty      zp_ptr+1
         ldy      #0
@lp:     lda      (zp_ptr),Y
         beq      @s
         jsr      OSWRCH
         iny
         bne      @lp
         inc      zp_ptr+1
         bne      @lp
@s:      rts


jimDMACPAGE:
         pha
         lda      #<jim_page_CHIPSET
         sta      fred_JIM_PAGE_LO
         lda      #>jim_page_CHIPSET
         sta      fred_JIM_PAGE_HI
         pla
         rts


aeris_test_pgm:
                  AE_WAIT           $1FF, $00, 12, 0           ; after vsync: time for the CPU to patch
                  AE_MOVE16I        $2, $00, $0830             ; R8: display off (hide M row 0 until LINE_MAIN_TOP)
ae_r5s:           AE_MOVE16I        $2, $00, $0501             ; R5 = 1+s: S adjust, moves M row 0 <==== patched
ae_r12m:          AE_MOVE16I        $2, $00, $0C00 | >(SCROLL_BASE/8)  ; M start address  <==== patched
ae_r13m:          AE_MOVE16I        $2, $00, $0D00 | <(SCROLL_BASE/8)  ;                  <==== patched
                  AE_MOVE16I        $2, $00, $0600 | M_DISP    ; R6 for M (S row 3 has passed)
                  AE_MOVE16I        $2, $00, $077F             ; R7 = 127: no vsync in M (S vsync has passed)

                  AE_WAIT           $1FF, $00, LINE_MAIN_TOP-1, 0
                  AE_MOVE16I        $2, $00, $0800             ; R8: display on: fixed top edge
                  AE_MOVE16I        $2, $00, $0400 | (M_ROWS-1) ; R4 for M: after S's end (line 31), before M row 9

                  AE_WAIT           $1FF, $00, 120, 0          ; M row >= 10 for every s
ae_r5m:           AE_MOVE16I        $2, $00, $0507             ; R5 = 7-s: M adjust, keeps S in place <==== patched
                  AE_MOVE16I        $2, $00, $0C00 | >(SCORE_ADDR/8) ; S start address, latched at S row 0
                  AE_MOVE16I        $2, $00, $0D00 | <(SCORE_ADDR/8)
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

                  ; the CPU patches through one JIM page
                  .assert (ae_r5m+3-aeris_test_pgm) < 256, error, "patched bytes must be in the first JIM page"
                  .assert (LINE_SCORE-LINE_MAIN_END) = 8, error, "gap between main and scoreboard changed"


                  .rodata
score_text:
         .byte    12, 17,132, 17,3
         .byte    "SCORE 000000  HI 99 "     ; 0
         .byte    17,7
         .byte    "LIVES 3     LEVEL 01"     ; 1
         .byte    17,6
         .byte    "  AERIS V-RUPTURE   "     ; 2
         .byte    0

test_data:
         .byte    17,128, 17,7, 12
         .byte    "This is a story     "     ; 0
         .byte    "about a little boy  "     ; 1
         .byte    "who wanted to scroll"     ; 2
         .byte    "smoothly but could  "     ; 3
         .byte    "not afford to turn  "     ; 4
         .byte    "his interrupts off. "     ; 5
         .byte    "                    "     ; 6
         .byte    17,129,"His only wish was   "       ; 7
         .byte    "for a magical copro "     ; 8
         .byte    "to fiddle with reg- "     ; 9
         .byte    "isters while he     "     ; 10
         .byte    "slept and dreamed of"     ; 11
         .byte    "fiddling with other "     ; 12
         .byte    "things.             ",17,128       ; 13
         .byte    "                    "     ; 14
         .byte    "And then he wanted a"     ; 15
         .byte    "scoreboard that kept"     ; 16
         .byte    "still while the rest"     ; 17
         .byte    "moved, so he tore   "     ; 18
         .byte    "the frame in two.   "     ; 19
         .byte    "                    "     ; 20
         .byte    " 1                  "     ; 21
         .byte    "  2                 "     ; 22
         .byte    "   3                "     ; 23
         .byte    "    4               "     ; 24
         .byte    "     5              "     ; 25
         .byte    "      6             "     ; 26
         .byte    "       7            "     ; 27
         .byte    "        8           "     ; 28
         .byte    "         9          "     ; 29
         .byte    "          0         "     ; 30
         .byte 0

                  .END
