#!/usr/bin/env python3
"""orbkeys.py - play ORBITAL SIEGE with real key press/release over the serial link.

A terminal (minicom) only sends characters, never "key released", so held keys
stall during the auto-repeat delay. This helper opens a small window, watches
key down/up there and sends the key state to the game as one byte:

    %100FRL00   L = left, R = right, F = fire  ($80 = nothing held)

It sends the byte on every change and every 50 ms while a key is held (the game
drops the state after 0.3 s of silence, so a lost byte can't leave the cannon
running). All other keys are sent as normal characters (P, Q, F, G, initials,
Return, Backspace, Ctrl-C), and everything the board prints appears in this
terminal, so the helper also works as a plain terminal for the monitor.

    venv/bin/pip install pygame-ce            # once (pyserial is already there)
    venv/bin/python orbsiege/orbkeys.py /dev/cu.usbserial-A901ROZL --load orbsiege/orbsiege.s28

--load FILE  types LO, sends the S-record file (paced), then RI and GO 1000.
Keys in the window: arrows or A/D (J/L) move, SPACE/W/I/up fire.
Close the window (or press Ctrl-Q in it) to quit. Keep minicom closed meanwhile.
Without pygame it falls back to tkinter, if your Python has it.
"""
import argparse
import sys
import threading
import time

import serial

LEFT, RIGHT, FIRE = 0x04, 0x08, 0x10


def reader(ser, stop):
    while not stop.is_set():
        try:
            data = ser.read(256)
        except serial.SerialException:
            break
        if data:
            sys.stdout.write(data.decode("latin-1").replace("\r", ""))
            sys.stdout.flush()


def send_file(ser, fn, line_delay):
    ser.write(b"LO\r")
    time.sleep(0.3)
    with open(fn, "rb") as f:
        lines = [l.strip() for l in f if l.strip()]
    for i, l in enumerate(lines):
        ser.write(l + b"\r")
        ser.flush()
        time.sleep(line_delay)
    time.sleep(0.5)
    ser.write(b"RI\r")
    time.sleep(0.3)
    ser.write(b"GO 1000\r")


class KeyState:
    """Tracks held movement keys and talks to the board."""

    def __init__(self, ser):
        self.ser, self.held, self.last, self.t = ser, set(), None, 0.0

    def state(self):
        s = 0x80
        for k in self.held:
            s |= k
        return s

    def send(self, force=False):
        s = self.state()
        now = time.monotonic()
        if force or s != self.last or (s != 0x80 and now - self.t > 0.05):
            self.ser.write(bytes([s]))
            self.last, self.t = s, now

    def text(self, ch):
        if ch:
            self.ser.write(ch.encode("latin-1", "ignore"))


def run_pygame(ks):
    import pygame
    pygame.init()
    scr = pygame.display.set_mode((460, 120))
    pygame.display.set_caption("ORBITAL SIEGE keys - keep this window in front")
    font = pygame.font.SysFont("Menlo", 15)
    K = pygame
    keymap = {K.K_LEFT: LEFT, K.K_a: LEFT, K.K_j: LEFT,
              K.K_RIGHT: RIGHT, K.K_d: RIGHT, K.K_l: RIGHT,
              K.K_SPACE: FIRE, K.K_UP: FIRE, K.K_w: FIRE, K.K_i: FIRE}
    clock = pygame.time.Clock()
    focus_lost = getattr(pygame, "WINDOWFOCUSLOST", -1)
    while True:
        for e in pygame.event.get():
            if e.type == pygame.QUIT:
                return
            if e.type == pygame.KEYDOWN:
                if e.key == pygame.K_q and e.mod & pygame.KMOD_CTRL:
                    return
                if e.key in keymap:
                    ks.held.add(keymap[e.key])
                    ks.send()                   # state first, so the game knows the helper
                if e.key in (pygame.K_UP, pygame.K_LEFT, pygame.K_RIGHT, pygame.K_DOWN):
                    continue                    # arrows: state only
                ch = e.unicode
                if e.key == pygame.K_RETURN or e.key == pygame.K_KP_ENTER:
                    ch = "\r"
                elif e.key == pygame.K_BACKSPACE:
                    ch = "\x08"
                ks.text(ch)                     # letters/space also as text (menus, initials)
            if e.type == pygame.KEYUP and e.key in keymap:
                ks.held.discard(keymap[e.key])
            if e.type == focus_lost:
                ks.held.clear()
        ks.send()
        scr.fill((20, 20, 20))
        s = ks.state()
        msg = ["Focus here and play.  arrows/A/D move, SPACE fire",
               "other keys go to the board as text; Ctrl-Q quits",
               "held: " + " ".join(n for b, n in ((LEFT, "LEFT"), (RIGHT, "RIGHT"), (FIRE, "FIRE")) if s & b)]
        for i, m in enumerate(msg):
            scr.blit(font.render(m, True, (220, 220, 220)), (10, 12 + i * 30))
        pygame.display.flip()
        clock.tick(100)


def run_tk(ks):
    import tkinter as tk
    root = tk.Tk()
    root.title("ORBITAL SIEGE keys - keep this window in front")
    lab = tk.Label(root, text="Focus here and play: arrows/A/D move, SPACE fire.\n"
                   "Other keys go to the board as text.", font=("Menlo", 13), padx=12, pady=12)
    lab.pack()
    keymap = {"Left": LEFT, "a": LEFT, "j": LEFT, "Right": RIGHT, "d": RIGHT, "l": RIGHT,
              "space": FIRE, "Up": FIRE, "w": FIRE, "i": FIRE}
    pending = {}                                # macOS Tk: auto-repeat can fake releases

    def down(e):
        k = keymap.get(e.keysym) or keymap.get(e.keysym.lower())
        if k:
            if k in pending:
                root.after_cancel(pending.pop(k))
            elif k in ks.held:
                return                          # auto-repeat of a held key
            ks.held.add(k)
            ks.send()
        if e.keysym in ("Up", "Down", "Left", "Right"):
            return
        ch = "\r" if e.keysym in ("Return", "KP_Enter") else "\x08" if e.keysym == "BackSpace" else e.char
        ks.text(ch)

    def up(e):
        k = keymap.get(e.keysym) or keymap.get(e.keysym.lower())
        if k:
            def rel():
                pending.pop(k, None)
                ks.held.discard(k)
            pending[k] = root.after(30, rel)

    def tick():
        ks.send()
        root.after(10, tick)

    root.bind("<KeyPress>", down)
    root.bind("<KeyRelease>", up)
    root.bind("<FocusOut>", lambda e: ks.held.clear())
    tick()
    root.mainloop()


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("port", help="serial port, e.g. /dev/cu.usbserial-A901ROZL")
    ap.add_argument("--baud", type=int, default=38400)
    ap.add_argument("--load", metavar="FILE", help="LO this .s28 first, then RI and GO 1000")
    ap.add_argument("--line-delay", type=float, default=0.04, help="seconds between S-record lines (default 0.04)")
    ap.add_argument("--tk", action="store_true", help="use tkinter instead of pygame")
    a = ap.parse_args()
    ser = serial.Serial(a.port, a.baud, timeout=0.05, rtscts=True)
    stop = threading.Event()
    threading.Thread(target=reader, args=(ser, stop), daemon=True).start()
    if a.load:
        print("[loading %s ...]" % a.load)
        send_file(ser, a.load, a.line_delay)
    ks = KeyState(ser)
    try:
        if a.tk:
            run_tk(ks)
        else:
            try:
                import pygame  # noqa: F401
            except ImportError:
                print("[pygame not found (venv/bin/pip install pygame-ce); trying tkinter]")
                run_tk(ks)
                return
            run_pygame(ks)
    finally:
        ks.held.clear()
        try:
            ks.send(force=True)
        except Exception:
            pass
        stop.set()
        ser.close()


if __name__ == "__main__":
    main()
