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


; 
; Aeris vs CRTC line numbering
; ============================
; MODE 2 in MOS 1.20, non-interlaced 288p
; 
; Reg   | Value      | Interp.as | Description 
; ------|------------|-----------|------------------------------
;    R4 | 38         |        39 | Total char rows, 312 rasters per field
;    R5 | 0          |         0 | Vertical adjust - we play with this later
;    R6 | 32         |        32 | Disp. rows, 256 rasters displayed
;    R7 | 35[1]      |        35 | Vertical sync char. row
;    R9 | 7          |         8 | Number of rasters per char. row
;
; [1]  - the MOS adds *TV + 1 to the table value &22
; 
; Aeris raster 0 = CRTC row 35, line 0 (the first hsync after vsync starts).
; Each raster ticks at hsync, after that line's pixels, so a write after
; WAIT n shows from line n+1.
; 
;   Aeris raster     | Char/scan |
;   -----------------|-----------|-------------------------------------------
;   0..31            | 35/0..38/7| 32 rasters
;   31..31+s-1       | -         | vertical adjust, R5 = s
;   32+s             | 0/0       | CRTC starts active display
;   39               | 0/7-s     | display enabled with R8 fixed top edge of screen (WAIT 38)
;   280+s            | 31/0      | last displayed char row 
;   288              | 31/7-s    | blank after end of display (last char row height was 8-s)
;
;
; 
; Frame length is constant: R5 adds s lines and row 31 loses s, so
; vsync-to-vsync stays 312 lines.



                  .include "oslib.inc"
                  .include "hardware.inc"
                  .include "mosrom.inc"
                  .include "aeris.inc"


                  .zeropage
zp_vs_ctr:        .res 1
zp_crtc_a:        .res 1
zp_ptr:           .res 2

                  .code

AEPROG_BASE = $010000

         lda      #$90
         ldx      #0
         ldy      #1
         jsr      OSBYTE

         lda      #22
         jsr      OSWRCH
         lda      #2
         jsr      OSWRCH

         lda      #17
         jsr      OSWRCH
         lda      #128
         jsr      OSWRCH

         lda      #12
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


         ldx      #<test_data
         stx      zp_ptr
         ldx      #>test_data
         stx      zp_ptr+1
         ldy      #0
@lp:     lda      (zp_ptr),Y
         beq      @s
         jsr      OSWRCH
         iny
         bne      @lp
         inc      zp_ptr+1
         bne      @lp
@s:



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

         lda      #$0
         sta      zp_crtc_a
         lda      #$6
         sta      zp_crtc_a+1

@mainloop:
         ldy      #1
@w2:     ldx      $240
@w:      cpx      $240              ; wait for vsync
         beq      @w
         dey
         bne      @w2

         inc      zp_vs_ctr

         lda      zp_vs_ctr
         and      #7
         eor      #7
         clc
         adc      #1
         sta      JIM+<(B+ae_ct0+1-aeris_test_pgm)             ; <--- ct0+1 = s + 1

         lda      zp_vs_ctr
         and      #7
         sta      JIM+<(B+ae_ra+3-aeris_test_pgm)              ; <--- ra+3 = 7-s
         clc
         adc      #1
         sta      JIM+<(B+ae_ct1+1-aeris_test_pgm)             ; <--- ct1+1 = 8-s


         lda      zp_vs_ctr
         and      #7
         eor      #7
         sta      JIM+<(B+ae_cr0+3-aeris_test_pgm)             ; <---- cr0+3 = s

         cmp      #7
         bne      @sa
         ; increment address
         clc
         lda      #80
         adc      zp_crtc_a
         sta      zp_crtc_a
         tax
         lda      #0
         adc      zp_crtc_a+1
         cmp      #$10
         bcc      @s1
         sbc      #$A
@s1:     sta      zp_crtc_a+1
         tay
         lda      #12
         sta      sheila_CRTC_IX
         tya
         sta      sheila_CRTC_DAT
         lda      #13
         sta      sheila_CRTC_IX
         txa
         sta      sheila_CRTC_DAT
@sa:     jmp      @mainloop


         rts


jimDMACPAGE:
         pha
         lda      #<jim_page_CHIPSET
         sta      fred_JIM_PAGE_LO
         lda      #>jim_page_CHIPSET
         sta      fred_JIM_PAGE_HI
         pla
         rts

RASTER_X := 39

aeris_test_pgm:
                  AE_MOVE16         $2, $23, $0000             ; black background
                  AE_WAIT           $1FF, $00, 12, 0           ; wait a bit after Vsync (time for maths in CPU program)
ae_cr0:           AE_MOVE16I        $2, $00, $0505             ; vertical adjust (this frame) <====== s [0..7]
                  AE_WAIT           $1FF, $00, RASTER_X-1, 0   ; this waits until just after display is guaranteed to start
                  AE_MOVE16I        $2, $00, $0800             ; enable output (disabled at end of previous frame)

                  AE_WAIT           $1FF, $00, 50, 0           ; draw a copper bar for no particular reason
ae_cr1:           AE_MOVE16         $2, $23, $0FFF             ; red
                  AE_WAITH
                  AE_MOVE16         $2, $23, $0400
                  AE_WAITH
                  AE_MOVE16         $2, $23, $0800
                  AE_WAITH
                  AE_MOVE16         $2, $23, $0900
                  AE_WAITH
                  AE_MOVE16         $2, $23, $0A00
                  AE_WAITH
                  AE_MOVE16         $2, $23, $0B00
                  AE_WAITH
                  AE_MOVE16         $2, $23, $0C00
                  AE_WAITH
                  AE_MOVE16         $2, $23, $0D00
                  AE_WAITH
                  AE_MOVE16         $2, $23, $0C00
                  AE_WAITH
                  AE_MOVE16         $2, $23, $0B00
                  AE_WAITH
                  AE_MOVE16         $2, $23, $0A00
                  AE_WAITH
                  AE_MOVE16         $2, $23, $0900
                  AE_WAITH
                  AE_MOVE16         $2, $23, $0800
                  AE_WAITH
                  AE_MOVE16         $2, $23, $0400
                  AE_WAITH
                  AE_MOVE16         $2, $23, $0FFF
                  AE_WAITH
                  AE_MOVE16         $2, $23, $0000
                  

                  AE_WAIT           $1FF, 0, RASTER_X+240, 0   ; We should now be 1..8 rasters from start of row 31
                  AE_MOVE16         $2, $23, $0033             ; teal
ae_ct0:           AE_MOVEC          0, 3                       ; count down 1..8 lines of delay <===== s + 1
ae_lp0:           AE_WAITH
                  AE_DSZ            0
                  AE_BRA            ae_lp0
                  ; RASTER = RASTER_X+241 + s
                  AE_MOVE16         $2, $23, $0300             ; burgundy
ae_ra:            AE_MOVE16I        $2, $00, $0900             ; set short line 8..1 lines <==== 7 - s
ae_ct1:           AE_MOVEC          0, 3                       ; number of hsyncs 1..8 <==== 8 - s
ae_lp1:           AE_WAITH
                  AE_DSZ            0
                  AE_BRA            ae_lp1
                  ; RASTER = RASTER_X+241 + s + 8 - s = RASTER_X+249 = 288
                  AE_MOVE16I        $2, $00, $0830             ; reset display off
                  AE_MOVE16I        $2, $00, $0907             ; normal sized char rows
                  AE_MOVE16         $2, $23, $0000             ; black


                  AE_WAIT           $1FF, $00, $1FF, 0         ; wait vsync

aeris_test_pgm_end:



         .rodata
test_data:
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
         .byte    " 1                  "     ; 15
         .byte    "  2                 "     ; 16
         .byte    "   3                "     ; 17
         .byte    "    4               "     ; 18
         .byte    "     5              "     ; 19
         .byte    "      6             "     ; 20
         .byte    "       7            "     ; 21
         .byte    "        8           "     ; 22
         .byte    "         9          "     ; 23
         .byte    "          0         "     ; 24
         .byte    "           #        "     ; 25
         .byte    "            !       "     ; 26
         .byte    "             $      "     ; 27
         .byte    "              %     "     ; 28
         .byte    "               &    "     ; 29
         .byte    "                *   "     ; 30
         .byte 0

                  .END