; Aeris program macros for vasm6502_oldstyle with -dotdir (as in the
; advent816 Makefile).
; Same encodings as the ca65 aeris.inc. Notes:
; - vasm has no general unary < / > (they are only selectors at the start of
;   an immediate or data operand), so bytes are picked with shifts and masks.
; - vasm's operator precedence differs from C and ca65 (& and | bind tighter
;   than + and *), so every argument and sub-expression is bracketed.
; - Branch offsets use a per-call symbol (\@ = unique id per call).

		.macro	AE_WAIT, VM, HM, V, H
		.byte	$00 | (((\VM) & $1E0) >> 5)
		.byte	((((\VM) & $01F) << 3) | (((\HM) & $1C) >> 2))
		.byte	((((\HM) & 3) << 6) | (((\V) & $1F8) >> 3))
		.byte	((((\V) & $07) << 5) | ((\H) & $1F))
		.endm

		.macro	AE_SKIP, VM, HM, V, H
		.byte	$10 | (((\VM) & $1E0) >> 5)
		.byte	((((\VM) & $01F) << 3) | (((\HM) & $1C) >> 2))
		.byte	((((\HM) & 3) << 6) | (((\V) & $1F8) >> 3))
		.byte	((((\V) & $07) << 5) | ((\H) & $1F))
		.endm

		.macro	AE_MOVE16I, b, h, D16
		.byte	$20 | ((\b) & $0F)
		.byte	(\h)
		.byte	(((\D16) >> 8) & $FF)
		.byte	((\D16) & $FF)
		.endm

		.macro	AE_MOVE16, b, h, D16
		.byte	$30 | ((\b) & $0F)
		.byte	(\h)
		.byte	(((\D16) >> 8) & $FF)
		.byte	((\D16) & $FF)
		.endm

		.macro	AE_MOVE, b, h, d
		.byte	$40 | ((\b) & $0F)
		.byte	((\h) & $FF)
		.byte	((\d) & $FF)
		.endm

		.macro	AE_BRA, sym
aer\@		.equ	(\sym) - (* + 3)
		.byte	$50
		.byte	(((aer\@) >> 8) & $FF)
		.byte	((aer\@) & $FF)
		.endm

		.macro	AE_BRAL, p, sym
aer\@		.equ	(\sym) - (* + 3)
		.byte	$58 | ((\p) & $07)
		.byte	(((aer\@) >> 8) & $FF)
		.byte	((aer\@) & $FF)
		.endm

		.macro	AE_MOVEP, p, sym
aer\@		.equ	(\sym) - (* + 3)
		.byte	$70 | ((\p) & $07)
		.byte	(((aer\@) >> 8) & $FF)
		.byte	((aer\@) & $FF)
		.endm

		.macro	AE_MOVEC, c, imm
		.byte	$80 | ((\c) & $07)
		.byte	(\imm)
		.endm

		.macro	AE_PLAY, p, n
		.byte	$90 | ((\p) & $07)
		.byte	(\n)
		.endm

		.macro	AE_PLAY16, p, n
		.byte	$98 | ((\p) & $07)
		.byte	(\n)
		.endm

		.macro	AE_ADDC, c, imm
		.byte	$A0 | ((\c) & $07)
		.byte	((\imm) & $FF)
		.endm

		.macro	AE_ADDP, c, imm
		.byte	$A8 | ((\c) & $07)
		.byte	((\imm) & $FF)
		.endm

		.macro	AE_MOVECC, c1, c2
		.byte	$B0
		.byte	((((\c1) & $07) << 4) | ((\c2) & $07))
		.endm

		.macro	AE_MOVEPP, p1, p2
		.byte	$B1
		.byte	((((\p1) & $07) << 4) | ((\p2) & $07))
		.endm

		.macro	AE_SYNC
		.byte	$C1
		.endm

		.macro	AE_UNSYNC
		.byte	$C0
		.endm

		.macro	AE_RET, p
		.byte	$D8 | ((\p) & $07)
		.endm

		.macro	AE_DSZ, c
		.byte	$E0 | ((\c) & $07)
		.endm

		.macro	AE_WAITH
		.byte	$F0
		.endm
