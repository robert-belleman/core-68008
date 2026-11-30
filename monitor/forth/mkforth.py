#!/usr/bin/env python3
r"""mkforth.py - turn kernel.fs (eForth kernel source) into kernel.inc (vasm).

    python3 mkforth.py kernel.fs > kernel.inc

kernel.fs holds the whole eForth dictionary of the ROM. It is a small
metacompiler, not a Forth system: it lays down headers and threaded code
as vasm data directives, and the assembler does the rest.

  CODE name [IMMEDIATE] [COMPILE-ONLY]   machine code word; the lines up to
      ...asm...                          END-CODE are copied as they are
  END-CODE                               (end with NXT)
  : name ... ; [IMMEDIATE] [COMPILE-ONLY]   colon word
  :H name ... ;                          colon word without a header
  USER name expr                         user variable (offset from UP = A4)
  CONSTANT name expr                     constant (expr: a vasm expression)
  ASM ... END-ASM                        raw assembler lines, no header

In a colon body:
  123 -5 $1F         literal
  #{expr}            literal of a vasm expression, e.g. #{doVAR}
  ['] name           literal: the word's execution token
  [CHAR] c           literal: the character code
  COMPILE name       compiles COMPILE and the word (compiled at run time)
  [COMPILE] name     compiles the word even if its name is a keyword below
  IF ELSE THEN BEGIN UNTIL AGAIN WHILE REPEAT FOR NEXT DO ?DO LOOP +LOOP
                     control structures (resolved here)
  ." text"  S" text"  $" text"  ABORT" text"   inline strings
  ( comment )  \ comment to the end of the line

Every word name gets the assembler label f_<name>, with punctuation spelt
out (DUP -> f_DUP, 2! -> f_2_store, ?branch -> f_q_branch). The header
before it has the label n_<name> (name field). FORTH_LAST is the name field
of the last word with a header.
"""
import re
import sys

PUNCT = {
    '!': 'store', '@': 'fetch', '+': 'plus', '-': 'minus', '*': 'star',
    '/': 'slash', '<': 'lt', '>': 'gt', '=': 'eq', "'": 'tick', '"': 'quote',
    '.': 'dot', ',': 'comma', ':': 'colon', ';': 'semi', '?': 'q', '#': 'num',
    '$': 'str', '[': 'lb', ']': 'rb', '(': 'lp', ')': 'rp', '\\': 'bs',
    '^': 'caret', '|': 'bar', '&': 'amp', '%': 'pct', '~': 'tilde',
    '{': 'lc', '}': 'rc', '_': 'us',
}

F_IMM = 0x80
F_CO = 0x40


def label(name):
    parts = []
    run = ''
    for ch in name:
        if ch.isalnum():
            run += ch
        else:
            if run:
                parts.append(run)
                run = ''
            if ch not in PUNCT:
                raise SystemExit('mkforth: no label spelling for %r in %r' % (ch, name))
            parts.append(PUNCT[ch])
    if run:
        parts.append(run)
    return 'f_' + '_'.join(parts)


class Word:
    def __init__(self, name, kind, header=True):
        self.name = name
        self.kind = kind          # code, colon, user, const
        self.header = header
        self.flags = 0
        self.lines = []           # assembler lines of the body
        self.lab = label(name)


def die(msg, lno):
    raise SystemExit('kernel.fs:%d: %s' % (lno, msg))


def main():
    src = open(sys.argv[1]).read().split('\n')
    words = []
    out_order = []                # Word objects and raw line blocks
    labels = {}
    seq = [0]

    def newlab():
        seq[0] += 1
        return 'L%d' % seq[0]

    def add(w, lno):
        if w.lab in labels:
            die('duplicate word %r (label %s)' % (w.name, w.lab), lno)
        labels[w.lab] = w
        words.append(w)
        out_order.append(w)

    cur = None                    # colon word being compiled
    cstack = []                   # control-flow stack: (kind, label)
    pending_cells = []

    def cell(s):
        pending_cells.append(s)

    def flush():
        while pending_cells:
            chunk = pending_cells[:6]
            del pending_cells[:6]
            cur.lines.append('\tdc.l\t' + ','.join(chunk))

    def place(lab):
        flush()
        cur.lines.append(lab + ':')

    def string(prefix, text):
        cell(prefix)
        flush()
        b = text.encode('latin-1')
        if len(b) > 255:
            raise SystemExit('string too long')
        cur.lines.append('\tdc.b\t' + ','.join(str(x) for x in [len(b)] + list(b)))
        cur.lines.append('\teven')

    i = 0
    while i < len(src):
        line = src[i]
        lno = i + 1
        i += 1
        s = line.strip()
        if cur is None and (s.startswith('CODE ') or s == 'ASM'):
            if s == 'ASM':
                block = []
                while i < len(src) and src[i].strip() != 'END-ASM':
                    block.append(src[i])
                    i += 1
                i += 1
                out_order.append(block)
                continue
            toks = s.split()
            w = Word(toks[1], 'code')
            for f in toks[2:]:
                if f == 'IMMEDIATE':
                    w.flags |= F_IMM
                elif f == 'COMPILE-ONLY':
                    w.flags |= F_CO
                else:
                    die('unknown flag ' + f, lno)
            while i < len(src) and src[i].strip() != 'END-CODE':
                w.lines.append(src[i])
                i += 1
            if i >= len(src):
                die('CODE without END-CODE', lno)
            i += 1
            add(w, lno)
            continue
        # token level
        pos = 0
        n = len(line)

        def token():
            nonlocal pos
            while pos < n and line[pos] in ' \t':
                pos += 1
            if pos >= n:
                return None
            st = pos
            while pos < n and line[pos] not in ' \t':
                pos += 1
            return line[st:pos]

        def need():
            t = token()
            if t is None:
                die('word expected', lno)
            return t

        while True:
            t = token()
            if t is None:
                break
            if t == '\\':
                break
            if t == '(':
                e = line.find(')', pos)
                if e < 0:
                    die('( without )', lno)
                pos = e + 1
                continue
            if cur is None:
                if t in (':', ':H'):
                    cur = Word(need(), 'colon', header=(t == ':'))
                    add(cur, lno)
                    cstack = []
                elif t == 'USER':
                    w = Word(need(), 'user')
                    w.lines.append('\tdc.l\t' + need())
                    add(w, lno)
                elif t == 'CONSTANT':
                    w = Word(need(), 'const')
                    w.lines.append('\tdc.l\t' + need())
                    add(w, lno)
                elif t in ('IMMEDIATE', 'COMPILE-ONLY'):
                    w = words[-1]
                    w.flags |= F_IMM if t == 'IMMEDIATE' else F_CO
                else:
                    die('unexpected %r outside a definition' % t, lno)
                continue
            # inside a colon definition
            if t == ';':
                cell(label('EXIT'))
                flush()
                if cstack:
                    die('unresolved control structure in ' + cur.name, lno)
                cur = None
                continue
            if t in ('."', 'S"', '$"', 'ABORT"'):
                e = line.find('"', pos + 1)
                if e < 0:
                    die('string without closing "', lno)
                text = line[pos + 1:e]
                pos = e + 1
                rt = {'."': '."|', 'S"': 'S"|', '$"': '$"|', 'ABORT"': 'abort"|'}[t]
                string(label(rt), text)
                continue
            if t == "[']":
                cell(label('doLIT'))
                cell(label(need()))
                continue
            if t == '[CHAR]':
                cell(label('doLIT'))
                cell(str(ord(need()[0])))
                continue
            if t == 'COMPILE':
                cell(label('COMPILE'))
                cell(label(need()))
                continue
            if t == '[COMPILE]':
                cell(label(need()))
                continue
            if t.startswith('#{') and t.endswith('}'):
                cell(label('doLIT'))
                cell(t[2:-1])
                continue
            if t == 'IF':
                L = newlab()
                cell(label('?branch'))
                cell(L)
                cstack.append(('if', L))
                continue
            if t == 'ELSE':
                k, L = cstack.pop()
                if k != 'if':
                    die('ELSE without IF', lno)
                L2 = newlab()
                cell(label('branch'))
                cell(L2)
                place(L)
                cstack.append(('if', L2))
                continue
            if t == 'THEN':
                k, L = cstack.pop()
                if k != 'if':
                    die('THEN without IF', lno)
                place(L)
                continue
            if t == 'BEGIN':
                L = newlab()
                place(L)
                cstack.append(('begin', L))
                continue
            if t in ('UNTIL', 'AGAIN'):
                k, L = cstack.pop()
                if k != 'begin':
                    die(t + ' without BEGIN', lno)
                cell(label('?branch' if t == 'UNTIL' else 'branch'))
                cell(L)
                continue
            if t == 'WHILE':
                L = newlab()
                cell(label('?branch'))
                cell(L)
                b = cstack.pop()
                if b[0] != 'begin':
                    die('WHILE without BEGIN', lno)
                cstack.append(('while', L))
                cstack.append(b)
                continue
            if t == 'REPEAT':
                k, L = cstack.pop()
                k2, L2 = cstack.pop()
                if k != 'begin' or k2 != 'while':
                    die('REPEAT without BEGIN WHILE', lno)
                cell(label('branch'))
                cell(L)
                place(L2)
                continue
            if t == 'FOR':
                cell(label('>R'))
                L = newlab()
                place(L)
                cstack.append(('for', L))
                continue
            if t == 'NEXT':
                k, L = cstack.pop()
                if k != 'for':
                    die('NEXT without FOR', lno)
                cell(label('(next)'))
                cell(L)
                continue
            if t in ('DO', '?DO'):
                Lleave = newlab()
                Lbody = newlab()
                cell(label('(do)' if t == 'DO' else '(?do)'))
                cell(Lleave)
                place(Lbody)
                cstack.append(('do', (Lleave, Lbody)))
                continue
            if t in ('LOOP', '+LOOP'):
                k, (Lleave, Lbody) = cstack.pop()
                if k != 'do':
                    die(t + ' without DO', lno)
                cell(label('(loop)' if t == 'LOOP' else '(+loop)'))
                cell(Lbody)
                place(Lleave)
                continue
            if re.fullmatch(r'-?\d+', t):
                cell(label('doLIT'))
                cell(t)
                continue
            if re.fullmatch(r'-?\$[0-9A-Fa-f]+', t):
                cell(label('doLIT'))
                cell(t)
                continue
            cell(label(t))
        # end of line
    if cur is not None:
        raise SystemExit('kernel.fs: definition of %s not ended' % cur.name)

    # check references
    known = set(labels) | {'EXIT'}
    o = sys.stdout
    o.write('; generated by mkforth.py from kernel.fs - do not edit\n\n')
    link = '0'
    last = None
    for item in out_order:
        if isinstance(item, list):
            o.write('\n'.join(item) + '\n')
            continue
        w = item
        if w.header:
            nb = w.name.encode('latin-1')
            if len(nb) > 31:
                raise SystemExit('name too long: ' + w.name)
            o.write('\n\teven\n\tdc.l\t%s\n' % link)
            nl = 'n_' + w.lab[2:]
            o.write('%s:\tdc.b\t%d,%s\t; %s\n\teven\n'
                    % (nl, len(nb) | w.flags, ','.join(str(x) for x in nb),
                       w.name.replace(';', 'semicolon')))
            link = nl
            last = nl
        else:
            o.write('\n\teven\n')
        o.write('%s:\n' % w.lab)
        if w.kind == 'colon':
            o.write('\tjsr\t(doLIST).l\n')
        elif w.kind == 'user':
            o.write('\tjsr\t(doUSER).l\n')
        elif w.kind == 'const':
            o.write('\tjsr\t(doCON).l\n')
        o.write('\n'.join(w.lines) + '\n')
    o.write('\nFORTH_LAST\tequ\t%s\n' % last)
    # referenced labels that are not words: report (they may be asm labels)
    refs = set()
    for w in words:
        if w.kind == 'colon':
            for ln in w.lines:
                if ln.startswith('\tdc.l\t'):
                    for c in ln[6:].split(','):
                        if c.startswith('f_'):
                            refs.add(c)
    missing = sorted(r for r in refs if r not in labels)
    if missing:
        raise SystemExit('mkforth: undefined words: ' + ' '.join(missing))


if __name__ == '__main__':
    main()
