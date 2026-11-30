#!/usr/bin/env python3
"""Rewrite objcopy S-records (S1/S3 data, S7/S9 end) as S2/S8 records
with 24-bit addresses, the .s28 format the MON68K LO and DU commands use.

    m68k-elf-objcopy -O srec prog.elf prog.srec
    python3 srec28.py prog.srec > prog.s28
"""
import sys

def rec(t, addr, data):
    body = bytes([3 + len(data) + 1]) + addr.to_bytes(3, "big") + data
    return "S%d%s%02X" % (t, body.hex().upper(), ~sum(body) & 0xFF)

def main(path):
    alen = {"1": 2, "2": 3, "3": 4, "7": 4, "8": 3, "9": 2}
    out, entry, n = ["S00600004844521B"], 0, 0     # S0 "HDR"
    for line in open(path):
        line = line.strip()
        if len(line) < 4 or line[0] != "S" or line[1] not in alen:
            continue
        raw = bytes.fromhex(line[2:])
        a = alen[line[1]]
        addr = int.from_bytes(raw[1:1 + a], "big")
        if addr > 0xFFFFFF:
            sys.exit("srec28: address $%X does not fit in 24 bits" % addr)
        if line[1] in "123":
            data = raw[1 + a:-1]
            for i in range(0, len(data), 16):
                out.append(rec(2, addr + i, data[i:i + 16]))
                n += 1
        else:
            entry = addr
    body = bytes([3]) + n.to_bytes(2, "big")
    out.append("S5%s%02X" % (body.hex().upper(), ~sum(body) & 0xFF))
    out.append(rec(8, entry, b""))
    sys.stdout.write("\n".join(out) + "\n")

if __name__ == "__main__":
    main(sys.argv[1])
