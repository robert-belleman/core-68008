#!/usr/bin/env python3
"""Plays ORBITAL SIEGE in the emulator by reading the game state from RAM.
usage: bot.py EMU MONITOR.BIN GAME.BIN VARS_HEX SECONDS [screens.txt]"""
import subprocess, sys, re
emu, mon, game, vars_, secs = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4], 16), float(sys.argv[5])
out = open(sys.argv[6] if len(sys.argv) > 6 else '/dev/null', 'w')
p = subprocess.Popen([emu, '-r', mon], stdin=subprocess.PIPE, stdout=out, stderr=subprocess.PIPE, text=True, bufsize=1)
def cmd(s): p.stdin.write(s + '\n'); p.stdin.flush()
def dump(off, n):
    cmd('@dump %X %X' % (vars_ + off, n))
    while True:
        l = p.stderr.readline()
        if l.startswith('[dump'): return bytes.fromhex(l.split(':')[1].strip(' ]\n'))
def w(b, o): return int.from_bytes(b[o:o+2], 'big', signed=True)
cmd('@charrom /tmp/game/charrom.bin'); cmd('@load %s 1000' % game); cmd('@send GO 1000'); cmd('@run 4000000'); cmd('@raw 20')
STEP = 80000          # 10 ms
log = []; last = None; t = 0.0; maxlevel = 1
while t < secs:
    s = dump(0, 0xFA + 160)
    bm = s[0xFA:0xFA+160]
    free = lambda x: 0 <= x < 80 and not bm[x] and not bm[80+x]
    score = int.from_bytes(s[8:12], 'big'); lives = w(s, 0xC); level = w(s, 0xE)
    px, fx, fy = w(s, 0x10), w(s, 0x1E), w(s, 0x20); shot = s[0x48]; nal = w(s, 0x26)
    ufo, ux = s[0x49], w(s, 0x2A); alive = s[0x52:0x52+55]
    st = (score, lives, level, nal, ufo); ut = w(s, 0x30)
    if int(t*100) % 500 == 0: log.append('ut %d' % ut)
    if st != last: log.append('%7.2fs score %6d lives %d wave %d raiders %2d ufo %d' % (t, *st)); last = st
    if level > maxlevel: maxlevel = level
    # target: the bonus ship if it is there, else the column with the lowest raider nearest to us
    keys = []
    if ufo: tx = ux + w(s, 0x2C) * 6
    else:
        best = None
        for c in range(11):
            for r in range(4, -1, -1):
                if alive[r*11+c]:
                    fd, fs = w(s, 0x22), max(1, w(s, 0x24))
                    tt = (20 - (fy + r*2)); dl = max(2, (nal*2//5 + 2)*6//(level+5))
                    lead = 0 if fs > tt else fd * (1 + (tt - fs)//dl)
                    for x in (fx + c*4 + lead, fx + c*4 + 1 + lead):
                        if r*2 + fy >= 17 or free(x):
                            d = abs(x - (px+1))
                            if best is None or d < best[0]: best = (d, x)
                    break
        tx = best[1] if best else px + 1
    # dodge bombs right above us
    danger = False
    for i in range(8):
        b = s[0x8A + i*8: 0x8A + i*8 + 8]
        if b[0] and abs(w(b, 2) - (px+1)) <= 2 and w(b, 4) >= 17: danger = True
    if danger: keys.append('64' if px < 40 else '61')
    elif tx > px + 1: keys.append('64')
    elif tx < px + 1: keys.append('61')
    if not shot and (free(px+1) or fy >= 9): keys.append('20')
    if keys: cmd('@raw ' + ' '.join(keys))
    cmd('@run %d' % STEP); t += STEP / 8e6
    if lives == 0 and st[1] == 0: pass
cmd('@screen'); cmd('@pgm /tmp/game/bot.pgm'); cmd('@tickstat')
p.stdin.close(); err = p.stderr.read(); p.wait()
print('\n'.join(log)); print('max wave', maxlevel); print([l for l in err.splitlines() if 'tick' in l])
