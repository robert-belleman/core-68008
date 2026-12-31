# Gotek (FlashFloppy) for the Elektor Junior floppy card

* `mkhfe.sh`: makes blank HFE images on a stock Mac (sh, printf, head, tr
  only). `./mkhfe.sh DSKA0000.HFE DSKA0001.HFE` (`chmod +x` it first, or run
  it with `sh mkhfe.sh ...`). Default 80 tracks x 2 sides; `TRACKS=40 SIDES=1`
  for smaller ones. About 2 MB each.
* `FF.CFG`: copy to the root of the USB stick.

Format: HFE v1, 300 rpm, 2 us cells (header bitrate 250), 12500 bytes per
side per track = 200 ms. The card writes FM at 125 kbit/s (pulses 4/8 us
apart), which FlashFloppy records as raw cells, so writes work. Blank
tracks hold a pulse every 4 us (idle mark line), so they read as "no
record", like a fresh disk.

Hardware: the drive select comes only from the Gotek's jumper; the image
and FF.CFG don't care. Use whichever `DK n` the Gotek answers on (S0 =
pin 10 = `DK 0`, S1 = pin 12 = `DK 1`; Rob's answers on `DK 3`), and keep
any other drive off that select. Side select (pin 32) needs the PB4 mod;
tracks 80-159 in the monitor = side 1.
