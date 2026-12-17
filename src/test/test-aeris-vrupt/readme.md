# test-aeris-vrupt

Vertical rupture on Aeris: a smooth-scrolling MODE 2 main area (160 x 216,
the advent816 play area) above a fixed 3-row scoreboard with its own screen
memory at &2880-&2FFF (just below the normal 20K screen).

## Two CRTC frames per TV frame

The CRTC is run as two frames, one after the other, in each 312-line TV
frame. Each has its own start address:

| CRTC frame | Shows             | R4 (rows) | R6 | R7         | R5 (adjust) | Start address        |
|------------|-------------------|-----------|----|------------|-------------|----------------------|
| scoreboard | scoreboard, vsync | 9 (10)    | 3  | 6 (vsync)  | 1+s         | fixed &2880          |
| main       | scrolling area    | 27 (28)   | 28 | 127 (none) | 7-s         | scrolls in 3000-7FFF |

R9 = 7 throughout. s (0..7) is the fine scroll.

A CRTC frame adds its R5 adjust lines at its end, so:

- the scoreboard frame's adjust (1+s) comes before the main area and moves
  it down by 1+s lines: this is the fine scroll;
- the main frame's adjust (7-s) comes after the main area and gives the
  lines back, so the scoreboard and the 312-line frame stay fixed.

## Line map

Aeris raster numbers: line 0 is the first line of vsync (Aeris counts from
the leading edge of vsync), which falls on row 6 of the scoreboard frame.
A write after `WAIT n` lands in line n after its pixels and shows from line
n+1.

| Lines           | Count   | What it is                                                        |
|-----------------|---------|-------------------------------------------------------------------|
| 0-31            | 32      | end of the scoreboard frame: its rows 6-9, blank (vsync at line 0) |
| 32 to 32+s      | 1+s     | scoreboard frame's R5 adjust, blank                               |
| 33+s to 256+s   | 224     | main frame: 28 rows, shown only on lines 40-255 (R8)              |
| 257+s to 263    | 7-s     | main frame's R5 adjust, blank                                     |
| 264-287         | 24      | scoreboard frame: rows 0-2, the scoreboard                        |
| 288-311         | 24      | scoreboard frame: rows 3-5, blank                                 |
| **Total**       | **312** |                                                                   |

The main area is a fixed 216-line window (40-255), then an 8-line black
gap, then the scoreboard (264-287).

## Register writes

Only Aeris writes the CRTC once it is running; the CPU patches 4 bytes of
the program after each vsync (both R5 values and the main start address).
Only the three R8 edges are timing-critical; each goes first in its group.

| WAIT | Writes                                    | Window it has to land in                          |
|------|-------------------------------------------|---------------------------------------------------|
| 12   | R8 off, R5=1+s, main start address, R6=28, R7=127 | after vsync and scoreboard row 3; before the scoreboard frame's end (31) |
| 39   | R8 on (top edge), R4=27                   | R4: after the scoreboard frame's end (31), before main row 9 ends (112+) |
| 120  | R5=7-s, scoreboard start address, R6=3, R7=6 | main frame at row 10 or later for every s      |
| 255  | R8 off (bottom edge)                      |                                                   |
| 263  | R8 on (scoreboard), R4=9                  | R4: after the main frame's end is latched (start of its last line) |

## Why not the firetrack short row (yet)

In firetrack the short row is in the middle of the CRTC frame. Here it
would be the last row of the main frame, and the CRTC checks R9 at two
different moments:

| Decision     | Checked at                     | Compare               |
|--------------|--------------------------------|-----------------------|
| end of row   | end of each line               | C9 = R9               |
| end of frame | start of a line                | C9 = R9 and C4 = R4   |

A 1-line last row (R9 = 0) would need R9 changed before its only line
starts, i.e. during the row before, which then fails its own end-of-row
check and runs on. A last row of 2 lines or more is fine: R9 written during
line 0 is in place before the last line starts.

So a variant with a last row of 9-s lines (R9 = 8-s, 9 down to 2) works,
with the scoreboard frame's adjust raised to 7+s and no main-frame adjust:

| Lines           | Count   | What it is                                                     |
|-----------------|---------|----------------------------------------------------------------|
| 0-31            | 32      | end of the scoreboard frame, blank (vsync at line 0)           |
| 32 to 38+s      | 7+s     | scoreboard frame's R5 adjust, blank                            |
| 39+s to 263     | 225-s   | main frame: 27 full rows plus a last row of 9-s lines          |
| 263             |         | (the last line of that, blanked: the 1-line gap)               |
| 264-287         | 24      | scoreboard                                                     |
| 288-311         | 24      | blank                                                          |
| **Total**       | **312** |                                                                |

Line 263 is always blanked: at s=0 it is a 9th line (RA=8, which repeats
line 0 of the row), and at other s showing it would move the bottom edge.
The main window moves down to about 47-262. Cost: a timing-critical R9
write in row 27 line 0 (before that line ends, as in firetrack) and R8
off/on on consecutive lines (262, 263).
