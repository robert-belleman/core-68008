# ORBITAL SIEGE

An original fixed-shooter for the core68008 board and the Elektor VDU card, in 68000 assembly (vasm).
It plays in the classic marching-formation style: a formation of raiders marches sideways, steps down at each edge and speeds up as it shrinks. You defend from a cannon behind four bunkers that crumble under fire, while a bonus ship crosses the top now and then.
The title, enemy designs and screens are my own, built from glyphs in your card's character ROM (charrom_1.bin).

![title](shot_title.png) ![playing](shot_play.png)

(Emulator screenshots, rendered with your character ROM at 10 scan lines per row.)

## Running it

```
make                      # -> orbsiege.s28 (or use the one in this folder)
```
At the monitor: `LO`, send `orbsiege.s28`, then `RI` and `GO 1000`.
`RI` resets the program registers, so the supervisor stack is back at $80000. When `GO` starts a program, the monitor writes a 6-byte frame below the current SSP. If an earlier program left SSP inside $1000-$3C00, that frame overwrites the game's code before it starts. The game then switches to its own stack, and it sets SSP back to $80000 when you quit.
The game runs on the VDU screen. You play from the serial terminal (minicom), which is also where the floppy messages appear.

The game programs the 6845 itself at start-up, with your 80x24 values (R0-R15 = 7F 50 62 08 18 0A 18 18 00 0A 49 09 00 00 00 00: 11 scan lines per row, your tuned values, in `crtc_tab` in siege.asm). It turns the cursor off while you play and sets R10 back to $49 when you quit.
`make nocrtc` builds a version that leaves R0-R9 and R11 alone and only writes R10 and R12/R13.
If your HS-to-RDY wire is fitted, the very first 6845 write waits for an HS that only comes once the 6845 is running. So run your BASIC set-up once after power-on, or take the wire off, as before.

## Keys

| Key | Action |
|---|---|
| A, J, `,` or cursor left | move left |
| D, L, `.` or cursor right | move right |
| S, K or cursor down | stop |
| SPACE, W, I or cursor up | fire |
| P | pause |
| Q | give up (in the game), back to the monitor (title screen) |
| F / G (title screen) | save / load the high scores on floppy |

A tap moves the cannon one column. Holding the key (terminal auto-repeat) keeps it moving at 25 columns per second.

### Mac key helper: orbkeys.py (recommended)

A terminal sends no key-up events, so keyboard control stalls during the auto-repeat delay. `orbkeys.py` replaces minicom while you play. It opens a small window, watches real key presses and releases there, and sends the key state to the game as one byte (`%100FRL00`). It sends the byte on every change, and every 50 ms while a key is held. All other keys go to the board as normal characters, and the board's output appears in the terminal, so it also works as a terminal for the monitor.

```
cd ~/projects/core-68008
venv/bin/pip install pygame-ce        # once; pyserial is already in the venv
venv/bin/python orbsiege/orbkeys.py /dev/cu.usbserial-A901ROZL --load orbsiege/orbsiege.s28
```

- `--load` types `LO`, sends the file 40 ms per line, then `RI` and `GO 1000`. Leave it out if the game is already loaded.
- Click the window so it has focus. Arrows (or A/D, J/L) move, SPACE/W/I/up fire. Letters still work for P, Q, F, G and your initials.
- Close the window or press Ctrl-Q to quit. Keep minicom closed while the helper runs.
- The game drops the helper's state after 0.3 s without a byte, so a lost byte or a closed helper can't leave the cannon running. Once the game has seen the helper, A/D/W etc. arriving as text no longer steer, so they are not counted twice.
- If pygame can't be installed, `--tk` uses tkinter instead, if your Python has it.

### Push buttons (alternative)

Three push buttons on free 68681 inputs also give real press and release, without the Mac:

| Button | 68681 pin | J3 pin |
|---|---|---|
| Left | IP2 (U6 pin 36) | 9 |
| Right | IP3 (U6 pin 2) | 10 |
| Fire | IP4 (U6 pin 39) | 11 |
| Common | GND | 17-20 |

Each button connects its pin to GND. On the board these pins are pulled up by RN2. If RN2 is still out (from the RxDA fix), fit a 10k from each of the three pins to +5V (J3 pin 15/16).
The game only uses the buttons if all three inputs read high when it starts, so floating or shorted pins can't move the cannon by themselves. The keyboard keeps working alongside.
A short press moves one column, holding moves 25 columns per second, and holding fire shoots as soon as the shot is free. Fire also starts a game from the title screen.

## Rules

- 5 rows of 11 raiders: the top row scores 30, the next two 20, the bottom two 10. The bonus ship scores 50-300.
- One shot at a time. Shots and bombs cancel each other out.
- The formation's speed depends on how many raiders are left and on the wave number. If the formation reaches the cannon's row, the game is over.
- Bombs: up to 2 + wave/2 at once (at most 6). One in three is aimed at your column, and they fall faster in later waves.
- Each wave starts one row lower, up to 5 rows. The bunkers are rebuilt every wave.
- 3 cannons, plus one extra at 1500 points.
- High-score table: 8 entries with 3 initials. It lives in the program's data, so it survives `GO 1000` again but not a reload. F saves it as a 68-byte MON68K file named ORBSIEGE on track 79 (HS_TRACK in siege.asm), on the drive selected with DK, using the monitor's FDSAVE. G loads it back with FDLOAD and checks it first. This needs the monitor with the floppy commands. Use a disk or track that holds nothing else, because saving overwrites that track.

## How it works

- **Timing:** the 68681 counter/timer runs in timer mode (ACR = $70, X1/16, preload 2304). That sets ISR bit 3 at 50 Hz, which the game polls, so no interrupt is used. The baud-rate set bit stays as the monitor sets it, and ACR goes back to $00 on exit.
- **Screen:** every frame is built in a RAM buffer, compared with a copy of what's in video RAM, and only the changed bytes are written. A typical frame writes 5-20 bytes, and a formation step about 150. The game never reads video RAM.
- **Snow:** the game doesn't wait for blanking itself. With your HS-to-RDY noise killer, each write waits for HS. In the emulator, with a random 32-64 µs wait per access, the game still kept 50 frames per second. Without a noise killer you'll see flecks while things move.
- **Video RAM:** $CD000-$CD7FF (Junior $D000), row r at $CD000 + 80r. 6845 at $CD800/$CD801.
- **Memory:** code $1000-$23A9, then the variables (including two 1920-byte screen buffers) and a 2 KB stack, up to about $3D40.

## Testing (emulator)

`test/emu.c` is the floppy-monitor emulator with additions: `@ip M` (hold input port bits M low, i.e. press buttons), the VDU card (video RAM and 6845 registers), the 68681 timer, `@screen` (text dump of the screen), `@pgm FILE` (image using `@charrom FILE`), `@hswait 1` (models the HS wait on each VDU access), `@vdustat` and `@tickstat`. Build it next to the Musashi files from `monitor/test/emu/`.

`test/bot.py` plays the game in the emulator by reading the game state from RAM. With `make cheat` it reached wave 5, which tested wave changes, the extra life, a bonus-ship hit and invasion. With the normal build it tested deaths, game over and high-score entry. The floppy save and load were tested on the emulator's floppy model.

Not tested on real hardware: the feel of terminal auto-repeat, and whether the timer runs at exactly 50 Hz on your 68681. If the game runs at double speed, change TICK_N to 4608.
