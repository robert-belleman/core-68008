# ORBITAL SIEGE - fixed-shooter for the core68008 + Elektor VDU card
#
#   make            orbsiege.s28 (load with LO, start with GO 1000)
#   make nocrtc     orbsiege_nocrtc.s28: leaves the 6845 set-up alone (see README)
#   make cheat      orbsiege_cheat.s28: the cannon can't be hit (testing)
#   make clean

VASM  ?= /opt/homebrew/bin/vasmm68k_mot
FLAGS  = -quiet -m68000 -Fsrec -s28 -exec=start

all: orbsiege.s28

orbsiege.s28: siege.asm mon68k.inc
	$(VASM) $(FLAGS) -o $@ -L siege.lst siege.asm

nocrtc: siege.asm mon68k.inc
	$(VASM) $(FLAGS) -DINIT_CRTC=0 -o orbsiege_nocrtc.s28 siege.asm

cheat: siege.asm mon68k.inc
	$(VASM) $(FLAGS) -DCHEAT=1 -o orbsiege_cheat.s28 siege.asm

clean:
	rm -f orbsiege*.s28 siege.lst
