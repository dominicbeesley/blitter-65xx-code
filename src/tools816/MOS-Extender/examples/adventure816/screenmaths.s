; 
; MIT License
; 
; Copyright (c) 2023 Dossytronics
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

        .global _rle_ptr
        .global _rle_load_loop
        .global _rle_read
        .global _rle_len

        .section "text","acrx"

        .a16
        .x16

; ---------------------------------------------------------------
; uint16_t XY_to_dma_scr_adr16(int16_t x, int16_t y)
; ---------------------------------------------------------------
        global _XY_to_dma_scr_adr16
_XY_to_dma_scr_adr16:
        phy
        tax                              ; save X for later

        lda     6,S
        tay
        and     #$FFF8      
        asl     A       
        asl     A       
        asl     A       
        asl     A       
        sta     <r1                     ; r1 is now (y&FFF8) * $10

        asl     A       
        asl     A                       ; A is now (y&FFF8) * $40
        clc
        adc     <r1                     ; A is now (y&FFF8) * $50
        sta     <r1
        tya
        and     #7
        adc     <r1
        sta     <r1

        txa                             ; A = X
        and     #$FFFE
        asl     A
        asl     A                       ; A = X&FFFE << 2
        clc
        adc     <r1
        clc
        adc     _screen_base
        clc
        adc     #64

        cmp     #$8000
        bcc     .s1
        sec
        sbc     #$5000
.s1     ply
        rtl


        section "DONTMERGE_bss.near.screen_base.0","aurw"
        global _screen_base
_screen_base:   reserve 2

.endproc

