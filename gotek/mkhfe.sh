#!/bin/sh
# mkhfe.sh - make blank HFE floppy images for a Gotek running FlashFloppy,
# for the Elektor Junior floppy card on the 68008 core board.
#
# Uses only what a stock Mac has (sh, printf, head, tr): no HxC software,
# no Python.
#
#   ./mkhfe.sh DSKA0000.HFE [more.hfe ...]
#   TRACKS=40 SIDES=1 ./mkhfe.sh small.hfe
#
# Format: HFE v1, 80 tracks x 2 sides, 300 rpm, 2 us bit cells (header
# bitrate 250, the same cell size as a 720K disk). The card writes FM at
# 125 kbit/s: flux pulses 4 or 8 us apart, whole multiples of 2 us, so
# FlashFloppy records and plays them back exactly. Each track is 200 ms
# (100000 cells = 12500 bytes per side).
#
# A blank track is filled with a pulse every 4 us: what the card itself
# writes for an idle (mark) line. The monitor then sees "no record" on
# an unwritten track, as on a fresh real disk, and DS can write anywhere.

set -e
LC_ALL=C; export LC_ALL

TRACKS=${TRACKS:-80}
SIDES=${SIDES:-2}
BITRATE=250             # kbit/s in the HFE header; cell = 500/BITRATE us
RPM=300
FILL='\125'             # $55: flux every other cell = every 4 us

SIDELEN=$((BITRATE * 1000 * 2 * 60 / RPM / 8))  # bytes per side per track
TRKLEN=$((SIDELEN * SIDES))                     # HFE stores both sides
[ "$SIDES" -eq 1 ] && TRKLEN=$((SIDELEN * 2))   # (v1 always interleaves 2)
TRKBLKS=$(((TRKLEN + 511) / 512))

if [ $# -eq 0 ]; then
    echo "usage: $0 image.hfe [image.hfe ...]" >&2
    exit 1
fi
if [ "$TRACKS" -lt 1 ] || [ "$TRACKS" -gt 128 ] || \
   [ "$SIDES" -lt 1 ] || [ "$SIDES" -gt 2 ]; then
    echo "$0: TRACKS must be 1-128 and SIDES 1 or 2" >&2
    exit 1
fi

byte() { printf "\\$(printf '%03o' $(($1 & 255)))"; }
le16() { byte $1; byte $(($1 >> 8)); }
fill() { head -c $2 /dev/zero | tr '\000' "$1"; }   # fill CHAR COUNT

image() {
    # Block 0: disk header, rest 0xFF
    printf 'HXCPICFE'
    byte 0                  # format revision
    byte $TRACKS
    byte $SIDES
    byte 255                # track encoding: unknown (not IBM FM/MFM)
    le16 $BITRATE
    le16 $RPM
    byte 7                  # interface mode: generic Shugart DD
    byte 1                  # reserved
    le16 1                  # track list in block 1
    byte 255                # write allowed
    byte 255                # single step
    fill '\377' $((512 - 22))   # alt encodings off, padding

    # Block 1: track list (offset in blocks, length in bytes)
    t=0
    while [ $t -lt $TRACKS ]; do
        le16 $((2 + t * TRKBLKS))
        le16 $TRKLEN
        t=$((t + 1))
    done
    fill '\377' $((512 - TRACKS * 4))

    # Track data: 256 bytes side 0, 256 bytes side 1, ... (all the same)
    fill "$FILL" $((TRACKS * TRKBLKS * 512))
}

for f in "$@"; do
    image > "$f"
    echo "$f: $TRACKS tracks x $SIDES sides, $(wc -c < "$f" | tr -d ' ') bytes"
done
