#!/usr/bin/env bash
# doprof.sh - run the decode6502 profilers (block, instr, call) on a capture
#
# Usage: ./doprof.sh [trace.bin] [program]
#   trace    default /mnt/c/Users/domin/Downloads/temp.bin
#   program  default wander; its labels come from $BUILD/<program>.swi (make)
# Outputs go to the build folder as <program>_prof_<type>.txt.
# DECODE6502 and BUILD override the decoder binary and the output folder.

set -e

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(realpath "$HERE/../../../../..")
BUILD=${BUILD:-$REPO/build/tools816/MOS-Extender/examples/adventure816}
TRACE=${1:-/mnt/c/Users/domin/Downloads/temp.bin}
PROG=${2:-wander}
DECODE6502=${DECODE6502:-$REPO/../6502Decoder/decode6502}
LABELS=$BUILD/$PROG.swi

[ -f "$LABELS" ] || { echo "no $LABELS - run make first" >&2; exit 1; }

for p in block instr call; do
	echo "profile $p..."
	"$DECODE6502" --cpu=65816 --pb=1 --phi2 --mem=00F -q --profile=$p \
		--labels="$LABELS" "$TRACE" > "$BUILD/${PROG}_prof_$p.txt"
done
echo "done: $BUILD/${PROG}_prof_{block,instr,call}.txt"
