;=============================================================================
; fdisk.asm - DK, DS, DL, DD: save memory to floppy disk and load it back
; through the Elektor Junior floppy-disk interface card
;
; The card (Elektor 11/1982 p. 11-42 and 12/1982 p. 12-48, G. de Cuyper) is
; the Ohio Scientific 505 design: no disk controller chip. A 6850 ACIA sends
; and receives the bit stream at 125 kbit/s (transmit clock = PHI2/8, the
; ACIA in its /1 mode); TTL gates turn TxD into FM pulses for the drive and a
; data separator (two monostables) turns the read pulses back into data and
; a receive clock. A 6821 PIA drives the head, the drive select lines and the
; write gate and reads the drive status. The software decides everything
; else: where a track starts (the index pulse), what is written, timing.
;
; On the core68008 the card's chips sit at (Rob's PCB has A2, not A4, on the
; chip selects; A3, A4, A6, A7 are not decoded):
;       $CC000 PIA port A / DDRA   $CC001 PIA CRA
;       $CC002 PIA port B / DDRB   $CC003 PIA CRB
;       $CC004 ACIA control/status $CC005 ACIA data
;
; PIA port A (inputs except PA6; drive signals are active low):
;       PA0, PA4  drive ready (tied to GND on the card: always "ready")
;       PA1 track 0, PA2 fault, PA5 write protect, PA7 index
;       PA6 output: drive select A input of IC15 (74LS138)
; PIA port B (outputs, active low): PB0 write gate, PB1 erase, PB2 step
;       direction (low = in), PB3 step, PB4 fault reset (on Rob's card: side
;       select through an inverter to pin 32, high = side 1), PB5 drive select B
;       input of IC15, PB6 low current (not wired on the card; the
;       monitor uses it as motor on, see below), PB7 head load. The 74LS138 is enabled
;       while PB7 (head load) is low or after a step pulse (FF1), and
;       decodes PA6/PB5: Y3 (PA6=1, PB5=1) -> SEL1 (pin 10), Y2 -> SEL2
;       (pin 12), Y1 -> SEL3 (pin 14), Y0 -> SEL4 (pin 6). The monitor calls
;       these drives 0-3. Motor on (pin 16) is tied to GND on the card:
;       always on. Modified card: cut pin 16 from GND and drive it from PB6
;       through a spare open-collector gate (74LS07); the monitor pulls PB6
;       low while a floppy command runs and waits 800 ms for the motor.
;
; Recording format. The serial framing is the one the card was built for
; (OS-65D): 1 start bit, 8 data bits, even parity, 1 stop bit, so one byte
; takes 11 bit cells = 88 us. Ohio's OS-65D sector layout is not used: the
; monitor writes its own simple format, one record per track:
;
;   index pulse, gap (the line idle, about 1 ms)
;   header  30 bytes: "M68", version 1, physical track, sequence number of
;           this track in the file (0 = first), number of tracks of the
;           file, 0, file start address (4), file length (4), address of
;           this track's data (4), byte count on this track (2), name (8,
;           space padded); all big-endian
;   CRC-16/CCITT (init $FFFF) of the header, high byte first
;   4 x $FF, then $A5 (gives the reader time to check the header)
;   data    the byte count from the header
;   CRC-16/CCITT of the data, then 3 x $FF
;
; A file occupies consecutive tracks, from the track given to DS. The bytes
; per track are chosen when the file is saved, from the measured rotation
; time (2048 at 300 rpm, 1536 at 360 rpm), and are recorded in each header,
; so DL does not need to know them. Every track is read back and compared
; after it is written. DD reads the header of each track to list the files.
;
; Timing comes from the ACIA itself: with the write gate off, each byte
; written to the transmitter takes exactly 88 us (11 bits at 125 kHz), so
; delays are counted in such "ticks". Track operations run with the
; interrupt mask at 7: the receiver has only one data register and must be
; read within one byte time.
;=============================================================================

FD_BASE         equ     WIN_BASE+$C000  ; Junior $C000
FD_PRA          equ     0               ; PIA port A / DDRA (CRA bit 2)
FD_CRA          equ     1
FD_PRB          equ     2               ; PIA port B / DDRB (CRB bit 2)
FD_CRB          equ     3
FD_ACS          equ     4               ; ACIA status (read) / control (write)
FD_ACD          equ     5               ; ACIA receive / transmit data

PA_TRK0         equ     1               ; port A bits (active low)
PA_WPROT        equ     5
PA_SELA         equ     6               ; output: 74LS138 A
PA_INDEX        equ     7
PB_WGATE        equ     0               ; port B bits (active low)
PB_ERASE        equ     1
PB_DIRIN        equ     2               ; low: step in (to higher tracks)
PB_STEP         equ     3
PB_SIDE         equ     4               ; side select (mod: PB4 -> inverter -> pin 32;
                                        ; high = side 1), was "fault reset"
PB_SELB         equ     5               ; 74LS138 B
PB_MOTOR        equ     6               ; motor on (the article's unused "low
                                        ; current" line; needs the pin 16 mod)
PB_HLOAD        equ     7

ACIA_MRESET     equ     $03
ACIA_MODE       equ     $58             ; /1, 8 bits + even parity + 1 stop, RTS high, no irq
AS_RDRF         equ     0
AS_TDRE         equ     1
AS_ERRS         equ     $70             ; framing, overrun, parity

FD_CYLS         equ     80              ; head positions 0..79 (40-track drive: 0..39)
FD_TRACKS       equ     2*FD_CYLS       ; tracks 0..79 side 0, 80..159 side 1
FD_MAXCHUNK     equ     2048            ; bytes per track at most
FD_HDRLEN       equ     30
FD_FILL         equ     4               ; $FF bytes after the header CRC
FD_DMARK        equ     $A5             ; data mark after them
FD_MAGICCRC     equ     $8B08           ; CRC-16/CCITT of "M68" (init $FFFF)
FD_OVH          equ     64              ; gap + header + marks + CRCs + tail, in ticks (with room)
FD_GAP          equ     512             ; PIA reads after the write gate goes on (>= 512 us)

; delays in ticks of 88 us
T_STEP          equ     137             ; 12 ms step rate
T_SETTLE        equ     228             ; 20 ms head settle after the last step
T_HEAD          equ     569             ; 50 ms after head load / drive select
T_SPINUP        equ     9091            ; 800 ms for the motor to reach speed
T_TIMEOUT       equ     11364           ; 1 s without an index pulse
TICKS_PER_MIN   equ     681818          ; 60 s / 88 us

; error codes (fd_errtab)
FDE_NOIDX       equ     1
FDE_NODATA      equ     2
FDE_HCRC        equ     3
FDE_FRAME       equ     4
FDE_DCRC        equ     5
FDE_SHORT       equ     6
FDE_WTRK        equ     7
FDE_WFILE       equ     8
FDE_CMP         equ     9
FDE_LONG        equ     10
FDE_WP          equ     11
FDE_FMT         equ     12
FDE_DMARK       equ     13
FDE_ABORT       equ     -2              ; API only: Ctrl-C/BREAK (other monitor errors: -1)

; header offsets
H_VER           equ     3
H_TRK           equ     4
H_SEQ           equ     5
H_NTRK          equ     6
H_FSTART        equ     8
H_FLEN          equ     12
H_TSTART        equ     16
H_TLEN          equ     20
H_NAME          equ     22

; working storage in v_recbuf (free while no LO runs)
fd_hdr          equ     v_recbuf                ; 30 (+2) bytes, even
fd_fstart       equ     v_recbuf+32
fd_flen         equ     v_recbuf+36
fd_loff         equ     v_recbuf+40             ; DL: destination - file start
fd_chunk        equ     v_recbuf+44
fd_period       equ     v_recbuf+48             ; (word) ticks per turn
fd_idxw         equ     v_recbuf+50             ; (word) ticks of index pulse
fd_name         equ     v_recbuf+52             ; 8 bytes
fd_trk0         equ     v_recbuf+60             ; (byte) first track of the file
fd_ntrk         equ     v_recbuf+61             ; (byte) tracks of the file
fd_seq          equ     v_recbuf+62             ; (byte) current sequence number
fd_mode         equ     v_recbuf+63             ; (byte) fd_read_track: 0 header, 1 load, 2 compare
fd_last         equ     v_recbuf+64             ; (byte) DD: last track to scan
fd_cnt          equ     v_recbuf+66             ; (word) DD: files found; DS, DL: tracks shown
fd_sp           equ     v_recbuf+68             ; stack pointer to return with (track I/O)
fd_try          equ     v_recbuf+72             ; (byte) tries left
fd_dest         equ     v_recbuf+74             ; DL: destination given, or -1
fd_lim          equ     v_recbuf+78             ; DL: last address the file may fill

; CRC macro: D7.W = CRC-16/CCITT updated with D0.B (A5 = fd_crctab, uses D1)
FDCRC           macro
                move.w  d7,d1
                lsr.w   #8,d1
                eor.b   d0,d1
                add.w   d1,d1
                lsl.w   #8,d7
                move.w  0(a5,d1.w),d1
                eor.w   d1,d7
                endm

;------------------------------------------------------------ DK
; DK [drive]   select drive 0-3 (SEL1-SEL4) and show its state: rotation,
;              index pulse, write protect; finds track 0.
cmd_dk:
                bsr     at_end
                beq     .go
                bsr     get_expr
                cmpi.l  #3,d0
                bhi     .bad
                move.b  d0,v_fdrive
                bsr     end_args
.go             move.w  #$2700,sr
                bsr     fd_on
                bsr     fd_drvname
                bsr     fd_index                ; first edge, then a whole turn
                bcs     .noidx
                bsr     fd_index
                bcs     .noidx
                move.w  d0,fd_period
                move.w  d1,fd_idxw
                bsr     fd_putrpm
                PRINT   ", index pulse "
                move.w  fd_idxw,d0
                bsr     fd_putms
                bsr     crlf
                bra     .trk
.noidx          PRINT   <"no index pulses (no disk, door open, other drive select,",13,10>
                PRINT   <"  or the drive is not ready)",13,10>
.trk            bsr     fd_recal
                PRINT   "Track 0 found after "
                bsr     putdec
                PRINT   " step(s) out. Write-protected: "
                btst    #PA_WPROT,FD_PRA(a4)
                bne     .wpn
                PRINT   "yes"
                bra     .pa
.wpn            PRINT   "no"
.pa             PRINT   ". Port A $"
                move.b  FD_PRA(a4),d0
                bsr     puthex2
                bsr     crlf
                bra     fd_off
.bad            ERROR   "drive is 0-3 (SEL1-SEL4)"

;------------------------------------------------------------ DS
; DS start end track [name]   save memory start..end (inclusive) on the
;                             disk from track on, read each track back
cmd_ds:
                bsr     get_range
                bsr     fd_gettrk
                move.b  d0,fd_trk0
                bsr     fd_getname
                bsr     end_args
; fd_save: D2 = start, D3 = end, fd_trk0, fd_name set. Returns on success
; (drive off), errors go to cmd_loop.
fd_save:        cmpi.l  #WIN_BASE-1,d3
                bhi     .src
                moveq   #ACC_R|ACC_B,d4
                bsr     chk_range
                move.l  d2,fd_fstart
                move.l  d3,d0
                sub.l   d2,d0
                addq.l  #1,d0
                move.l  d0,fd_flen
                bsr     fd_begin
                ; bytes per track from the rotation time
                moveq   #0,d0
                move.w  fd_period,d0
                move.l  d0,d1
                lsr.l   #5,d1                   ; 3% for speed variation
                sub.l   d1,d0
                move.w  fd_idxw,d1
                sub.l   d1,d0
                subi.l  #FD_OVH,d0
                andi.l  #$FFFFFF00,d0
                cmpi.l  #FD_MAXCHUNK,d0
                bls     .c1
                move.l  #FD_MAXCHUNK,d0
.c1             cmpi.l  #256,d0
                blt     .fast
                move.l  d0,fd_chunk
                move.l  fd_flen,d1              ; tracks = (len + chunk - 1) / chunk
                add.l   d0,d1
                subq.l  #1,d1
                divu.w  d0,d1
                moveq   #0,d5
                move.w  d1,d5                   ; tracks needed
                move.b  d1,fd_ntrk
                moveq   #0,d0
                move.b  fd_trk0,d0
                add.w   d1,d0
                cmpi.w  #FD_TRACKS,d0
                bhi     .room
                bsr     fd_drvname
                bsr     fd_putrpm
                PRINT   ", "
                move.l  fd_chunk,d0
                bsr     putdec
                PRINT   <" bytes per track",13,10>
                btst    #PA_WPROT,FD_PRA(a4)
                bne     .wpok
                moveq   #FDE_WP,d0
                bra     fd_fail_nt
.wpok           PRINT   "Saving $"
                bsr     fd_putfile
                bsr     fd_recal
                clr.b   fd_seq
                clr.w   fd_cnt
                clr.l   fd_loff
.trk            move.b  fd_trk0,d0
                add.b   fd_seq,d0
                bsr     fd_seek
                bsr     fd_puttrk
                move.b  #3,fd_try
.try            bsr     fd_mkhdr                ; (a failed read-back overwrites fd_hdr)
                movea.l fd_hdr+H_TSTART,a3
                move.w  fd_hdr+H_TLEN,d6
                bsr     fd_write_track
                tst.w   d0
                bne     .werr
                move.b  #2,fd_mode              ; read back and compare
                bsr     fd_read_track
                tst.w   d0
                beq     .tok
.werr           cmpi.w  #FDE_LONG,d0
                beq     fd_fail
                cmpi.w  #FDE_WP,d0
                beq     fd_fail
                cmpi.w  #FDE_NOIDX,d0
                beq     fd_fail
                subq.b  #1,fd_try
                beq     fd_fail
                PRINT   "r"
                bra     .try
.tok            bsr     fd_poll_abort
                addq.b  #1,fd_seq
                move.b  fd_seq,d0
                cmp.b   fd_ntrk,d0
                blo     .trk
                PRINT   <13,10,"Saved and verified.",13,10>
                bra     fd_off
.src            ERROR   "DS saves RAM or flash ($00000-$BFFFF)"
.fast           ERROR   "the disk turns too fast (less than 256 bytes fit on a track)"
.room           bsr     crlf
                PRINT   "Error: the file needs "
                move.l  d5,d0
                bsr     putdec
                PRINT   " tracks of "
                move.l  fd_chunk,d0
                bsr     putdec
                PRINT   " bytes; tracks "
                moveq   #0,d0
                move.b  fd_trk0,d0
                bsr     putdec
                PRINT   "-"
                move.l  #FD_TRACKS-1,d0
                bsr     putdec
                PRINT   <" have room for less",13,10>
                bra     cmd_loop

;------------------------------------------------------------ DL
; DL track [addr]   load the file that starts on track (to its own address,
;                   or to addr)
cmd_dl:
                bsr     fd_gettrk
                move.b  d0,fd_trk0
                moveq   #-1,d5                  ; no address given
                bsr     opt_expr
                bcs     .na
                bsr     chk_addr
                move.l  d0,d5
.na             bsr     end_args
                move.l  d5,fd_dest
                move.l  #RAM_TOP-1,fd_lim
; fd_load: fd_trk0, fd_dest (-1 = own address), fd_lim set. Returns on
; success (drive off) with fd_fstart, fd_flen, fd_loff; errors go to cmd_loop.
fd_load:        bsr     fd_begin
                bsr     fd_recal
                move.b  fd_trk0,d0
                bsr     fd_seek
                ; the first track's header says what the file is
                move.b  #4,fd_try
.h              clr.b   fd_mode
                bsr     fd_read_track
                tst.w   d0
                beq     .hok
                cmpi.w  #FDE_NOIDX,d0
                beq     fd_fail
                subq.b  #1,fd_try
                bne     .h
                bra     fd_fail
.hok            move.b  fd_hdr+H_TRK,d0
                cmp.b   fd_trk0,d0
                beq     .t0
                moveq   #FDE_WTRK,d0
                bra     fd_fail
.t0             tst.b   fd_hdr+H_SEQ
                beq     .first
                bsr     crlf
                PRINT   "Error: track "
                moveq   #0,d0
                move.b  fd_trk0,d0
                bsr     putdec
                PRINT   " is not the first track of a file (the file starts on track "
                move.b  fd_trk0,d0
                sub.b   fd_hdr+H_SEQ,d0
                andi.l  #$FF,d0
                bsr     putdec
                PRINT   <")",13,10>
                bra     cmd_loop
.first          move.l  fd_hdr+H_FSTART,fd_fstart
                move.l  fd_hdr+H_FLEN,fd_flen
                move.b  fd_hdr+H_NTRK,fd_ntrk
                lea     fd_hdr+H_NAME,a0
                lea     fd_name,a1
                moveq   #8-1,d0
.nm             move.b  (a0)+,(a1)+
                dbra    d0,.nm
                ; destination
                move.l  fd_dest,d5
                move.l  fd_fstart,d2
                tst.l   d5
                bmi     .own
                move.l  d5,d2
.own            move.l  d2,d0
                sub.l   fd_fstart,d0
                move.l  d0,fd_loff
                move.l  fd_flen,d3
                beq     .fmt
                add.l   d2,d3
                bcs     .dst
                subq.l  #1,d3
                cmp.l   fd_lim,d3
                bhi     .dst
                moveq   #ACC_W|ACC_B,d4
                bsr     chk_range
                PRINT   "Loading $"
                move.l  fd_fstart,-(sp)         ; show the destination range
                move.l  d2,fd_fstart
                bsr     fd_putfile
                move.l  (sp)+,fd_fstart
                clr.b   fd_seq
                clr.w   fd_cnt
.trk            move.b  fd_trk0,d0
                add.b   fd_seq,d0
                bsr     fd_seek
                bsr     fd_puttrk
                move.b  #4,fd_try
.try            move.b  #1,fd_mode
                bsr     fd_read_track
                tst.w   d0
                beq     .tok
                cmpi.w  #FDE_NOIDX,d0
                beq     fd_fail
                cmpi.w  #FDE_WTRK,d0
                bne     .rt
                bsr     fd_recal                ; seek error: find track 0 again
                move.b  fd_trk0,d0
                add.b   fd_seq,d0
                bsr     fd_seek
.rt             subq.b  #1,fd_try
                beq     fd_fail
                PRINT   "r"
                bra     .try
.tok            bsr     fd_poll_abort
                addq.b  #1,fd_seq
                move.b  fd_seq,d0
                cmp.b   fd_ntrk,d0
                blo     .trk
                PRINT   <13,10,"Loaded.",13,10>
                bra     fd_off
.fmt            moveq   #FDE_FMT,d0
                bra     fd_fail
.dst            bsr     fd_off
                bsr     crlf
                PRINT   "Error: the file ($"
                move.l  fd_flen,d0
                bsr     puthex5
                PRINT   <" bytes) does not fit in RAM at $">
                move.l  d2,d0
                bsr     puthex5
                bsr     crlf
                bra     cmd_loop

;------------------------------------------------------------ DD
; DD [first [last]]   list the files on the disk (reads track headers)
cmd_dd:
                moveq   #0,d2
                move.l  #FD_TRACKS-1,d3
                bsr     at_end
                beq     .a
                bsr     fd_gettrk
                move.l  d0,d2
                move.l  d0,d3
                bsr     at_end
                beq     .a
                bsr     fd_gettrk
                move.l  d0,d3
.a              bsr     end_args
                cmpi.l  #FD_TRACKS-1,d3
                bhi     .bad
                cmp.l   d2,d3
                blo     .bad
                move.b  d2,fd_trk0
                move.b  d3,fd_last
                bsr     fd_begin
                bsr     fd_recal
                PRINT   <"Tracks  Start  End    Bytes   Name",13,10>
                clr.w   fd_cnt
.trk            move.b  fd_trk0,d0
                bsr     fd_seek
                move.b  #2,fd_try
.try            clr.b   fd_mode
                bsr     fd_read_track
                tst.w   d0
                beq     .ok
                cmpi.w  #FDE_NOIDX,d0
                beq     fd_fail
                cmpi.w  #FDE_NODATA,d0          ; blank: no second try
                beq     .next
                subq.b  #1,fd_try
                bne     .try
                bra     .next
.ok             move.b  fd_hdr+H_TRK,d0
                cmp.b   fd_trk0,d0
                bne     .next
                tst.b   fd_hdr+H_SEQ
                bne     .next
                addq.w  #1,fd_cnt
                moveq   #0,d0
                move.b  fd_trk0,d0
                bsr     fd_put2
                PRINT   "-"
                move.b  fd_trk0,d0
                add.b   fd_hdr+H_NTRK,d0
                subq.b  #1,d0
                bsr     fd_put2
                PRINT   "   "
                move.l  fd_hdr+H_FSTART,d0
                bsr     puthex5
                PRINT   "  "
                add.l   fd_hdr+H_FLEN,d0
                subq.l  #1,d0
                bsr     puthex5
                PRINT   "  "
                move.l  fd_hdr+H_FLEN,d0
                bsr     fd_putdec7
                PRINT   " "
                lea     fd_hdr+H_NAME,a0
                bsr     fd_putname
                bsr     crlf
                move.b  fd_hdr+H_NTRK,d0        ; skip the file's other tracks
                subq.b  #1,d0
                add.b   d0,fd_trk0
.next           bsr     fd_poll_abort
                move.b  fd_trk0,d0
                cmp.b   fd_last,d0
                bhs     .end
                addq.b  #1,fd_trk0
                bra     .trk
.end            moveq   #0,d0
                move.w  fd_cnt,d0
                bsr     putdec
                PRINT   <" file(s)",13,10>
                bra     fd_off
.bad            ERROR   "the first track is above the last"


; fd_mkhdr: build the header for track fd_trk0+fd_seq of the file being saved
fd_mkhdr:
                lea     fd_hdr,a0
                move.b  #'M',(a0)+
                move.b  #'6',(a0)+
                move.b  #'8',(a0)+
                move.b  #1,(a0)+                ; version
                move.b  fd_trk0,d0
                add.b   fd_seq,d0
                move.b  d0,(a0)+                ; physical track
                move.b  fd_seq,(a0)+
                move.b  fd_ntrk,(a0)+
                clr.b   (a0)+
                move.l  fd_fstart,(a0)+
                move.l  fd_flen,(a0)+
                moveq   #0,d1
                move.b  fd_seq,d1
                move.l  fd_chunk,d2
                mulu.w  d2,d1                   ; offset of this track (< $C0000)
                move.l  d1,d3
                add.l   fd_fstart,d3
                move.l  d3,(a0)+                ; this track's address
                move.l  fd_flen,d4
                sub.l   d1,d4                   ; bytes left
                cmp.l   d2,d4
                bls     .last
                move.l  d2,d4
.last           move.w  d4,(a0)+                ; this track's count
                lea     fd_name,a1
                moveq   #8-1,d1
.nm             move.b  (a1)+,(a0)+
                dbra    d1,.nm
                rts

;------------------------------------------------------------ DT
; DT [rounds]   loopback test of the card alone: unplug the drive and link
;               WDA to RDA on the card. Sends 4096 bytes (0,1,2...) per round
;               and counts what comes back. Ctrl-C stops between rounds.
cmd_dt:
                bsr     opt_expr
                bcc     .n
                moveq   #1,d0
.n              bsr     end_args
                tst.l   d0
                beq     .bad
                cmpi.l  #9999,d0
                bhi     .bad
                move.w  d0,fd_cnt
                move.w  #$2700,sr
                bsr     fd_on
                PRINT   <"Loopback (WDA linked to RDA, drive unplugged): sent / received /",13,10>
                PRINT   <"out of sequence / parity, framing or overrun",13,10>
.round          move.b  #ACIA_MRESET,FD_ACS(a4)
                move.b  #ACIA_MODE,FD_ACS(a4)
                move.w  #4096,d2                ; bytes to send
                moveq   #0,d3                   ; next byte to send
                moveq   #0,d4                   ; received
                moveq   #0,d5                   ; out of sequence
                moveq   #0,d6                   ; receive errors
                moveq   #-1,d7                  ; last byte received
                movea.w #3000,a2                ; drain time after the last byte
.lp             move.b  FD_ACS(a4),d1
                btst    #AS_RDRF,d1
                beq     .tx
                move.b  FD_ACD(a4),d0
                addq.l  #1,d4
                andi.b  #AS_ERRS,d1
                beq     .sq
                addq.l  #1,d6
.sq             addq.b  #1,d7
                cmp.b   d0,d7
                beq     .rxok
                addq.l  #1,d5
                move.b  d0,d7
.rxok           bra     .lp                     ; (a drive that sends noise must not
                                        ; keep the drain going)
.tx             tst.w   d2
                beq     .drain
                btst    #AS_TDRE,d1
                beq     .lp
                move.b  d3,FD_ACD(a4)
                addq.b  #1,d3
                subq.w  #1,d2
                bra     .lp
.drain          subq.w  #1,a2
                cmpa.w  #0,a2
                bne     .lp
                PRINT   "4096 / "
                move.l  d4,d0
                bsr     putdec
                PRINT   " / "
                move.l  d5,d0
                bsr     putdec
                PRINT   " / "
                move.l  d6,d0
                bsr     putdec
                tst.l   d4
                bne     .some
                PRINT   "   nothing received (link, MF1/MF2, RDA input?)"
                bra     .eol
.some           cmpi.l  #4094,d4
                blo     .eol
                tst.l   d5
                bne     .eol
                tst.l   d6
                bne     .eol
                PRINT   "   OK"
.eol            bsr     crlf
                bsr     fd_poll_abort
                subq.w  #1,fd_cnt
                bne     .round
                bra     fd_off
.bad            ERROR   "DT rounds: 1-9999"

;------------------------------------------------------------ DR
; DR track   raw read of one turn of a track on drive v_fdrive: counts the
;            bytes and receive errors and shows the first 64 bytes
fd_rbuf         equ     v_recbuf+128            ; 64 bytes
fd_rstat        equ     v_recbuf+192            ; their ACIA status
cmd_dr:
                bsr     fd_gettrk
                move.b  d0,fd_trk0
                bsr     end_args
                bsr     fd_begin
                bsr     fd_recal
                move.b  fd_trk0,d0
                bsr     fd_seek
                bsr     fd_index                ; from the end of an index pulse
                bcs     .noidx
                move.b  #ACIA_MRESET,FD_ACS(a4)
                move.b  #ACIA_MODE,FD_ACS(a4)
                lea     fd_rbuf,a2
                lea     fd_rstat,a3
                moveq   #0,d4                   ; bytes
                moveq   #0,d5                   ; with errors
.w              move.b  FD_ACS(a4),d1
                btst    #AS_RDRF,d1
                bne     .r
                btst    #PA_INDEX,FD_PRA(a4)
                bne     .w
                bra     .done                   ; next index pulse: one turn
.r              move.b  FD_ACD(a4),d0
                cmpi.w  #64,d4
                bhs     .n
                move.b  d0,(a2)+
                move.b  d1,(a3)+
.n              addq.l  #1,d4
                andi.b  #AS_ERRS,d1
                beq     .w
                addq.l  #1,d5
                bra     .w
.done           bsr     fd_off
                PRINT   "Track "
                moveq   #0,d0
                move.b  fd_trk0,d0
                bsr     putdec
                PRINT   ", one turn: "
                move.l  d4,d0
                bsr     putdec
                PRINT   " bytes (a full turn holds about "
                moveq   #0,d0
                move.w  fd_period,d0
                bsr     putdec
                PRINT   "), "
                move.l  d5,d0
                bsr     putdec
                PRINT   <" with parity, framing or overrun errors",13,10>
                tst.l   d4
                beq     .x
                cmpi.l  #64,d4
                bls     .k
                moveq   #64,d4
.k              lea     fd_rbuf,a2
                lea     fd_rstat,a3
                moveq   #0,d3
.b              move.b  (a2)+,d0
                bsr     puthex2
                move.b  (a3)+,d1
                andi.b  #AS_ERRS,d1
                beq     .sp
                moveq   #'*',d0
                bsr     putc
                bra     .sp2
.sp             moveq   #' ',d0
                bsr     putc
.sp2            addq.w  #1,d3
                move.w  d3,d0
                andi.w  #15,d0
                bne     .nl
                bsr     crlf
.nl             cmp.w   d4,d3
                blo     .b
                andi.w  #15,d3
                beq     .x
                bsr     crlf
.x              PRINT   <"(* = byte with a receive error; a good MON68K track starts 4D 36 38)",13,10>
                bra     cmd_loop
.noidx          moveq   #FDE_NOIDX,d0
                bra     fd_fail_nt

;------------------------------------------------------------ helpers
; fd_gettrk: D0.L = track number argument (0..FD_TRACKS-1). Track numbers
; are decimal, or hex after a $. Anything else is refused, so that a name
; typed without a track ("DS 1000 2000 foo") is not taken as hex track $F.
fd_gettrk:
                movem.l d1/d4/a1,-(sp)
                bsr     skipsp
                cmpi.b  #'0',d0
                blo     .expr
                cmpi.b  #'9',d0
                bhi     .expr
                moveq   #0,d0
                moveq   #0,d4
.l              move.b  (a0),d1
                cmpi.b  #'0',d1
                blo     .end
                cmpi.b  #'9',d1
                bhi     .end
                addq.l  #1,a0
                addq.w  #1,d4
                cmpi.w  #3,d4
                bhi     .bad
                mulu.w  #10,d0
                andi.w  #$0F,d1
                add.w   d1,d0
                bra     .l
.end            tst.b   d1                      ; a number must end here
                beq     .chk
                cmpi.b  #' ',d1
                beq     .chk
                cmpi.b  #9,d1
                bne     .dec
                bra     .chk
.expr           cmpi.b  #'$',d0                 ; $hex; anything else is no number
                bne     .miss
                bsr     get_expr
.chk            movem.l (sp)+,d1/d4/a1
                cmpi.l  #FD_TRACKS-1,d0
                bhi     .bad
                rts
.dec            ERROR   "track numbers are decimal (or $hex)"
.miss           ERROR   "track number expected (decimal, or $hex)"
.bad            ERROR   "track is 0-159 (80-159: side 1)"

; fd_getname: optional name (up to 8 characters, or "quoted") -> fd_name
fd_getname:
                lea     fd_name,a1
                moveq   #8-1,d1
.c              move.b  #' ',(a1)+
                dbra    d1,.c
                bsr     at_end
                beq     .x
                bsr     skipsp
                lea     fd_name,a1
                moveq   #0,d1
                moveq   #' ',d4                 ; terminator
                cmpi.b  #'"',d0
                bne     .l
                moveq   #'"',d4
                addq.l  #1,a0
.l              move.b  (a0),d0
                beq     .e
                cmp.b   d4,d0
                beq     .q
                cmpi.b  #9,d0
                beq     .e
                cmpi.w  #8,d1
                bhs     .long
                move.b  d0,0(a1,d1.w)
                addq.w  #1,d1
                addq.l  #1,a0
                bra     .l
.q              cmpi.b  #'"',d4
                bne     .e
                addq.l  #1,a0                   ; closing quote
.e              rts
.x              rts
.long           ERROR   "the name has at most 8 characters"

; fd_putname: print the 8-character name at A0 without trailing spaces ("-" if empty)
fd_putname:
                movem.l d0-d1/a0,-(sp)
                moveq   #8,d1
.t              cmpi.b  #' ',-1(a0,d1.w)
                bne     .p
                subq.w  #1,d1
                bne     .t
                PRINT   "-"
                bra     .x
.p              subq.w  #1,d1
.l              move.b  (a0)+,d0
                bsr     putc
                dbra    d1,.l
.x              movem.l (sp)+,d0-d1/a0
                rts

; fd_putfile: "sssss-eeeee (n bytes) on tracks a-b, name" for fd_fstart/fd_flen
fd_putfile:
                move.l  fd_fstart,d0
                bsr     puthex5
                PRINT   "-$"
                add.l   fd_flen,d0
                subq.l  #1,d0
                bsr     puthex5
                PRINT   " ("
                move.l  fd_flen,d0
                bsr     putdec
                PRINT   " bytes), tracks "
                moveq   #0,d0
                move.b  fd_trk0,d0
                bsr     putdec
                PRINT   "-"
                add.b   fd_ntrk,d0
                subq.b  #1,d0
                bsr     putdec
                PRINT   ", name "
                lea     fd_name,a0
                bsr     fd_putname
                bra     crlf

; fd_puttrk: progress: the track number (16 per line)
fd_puttrk:
                move.l  d0,-(sp)
                move.w  fd_cnt,d0
                andi.w  #15,d0
                bne     .s
                tst.w   fd_cnt
                beq     .n
                bsr     crlf
                bra     .n
.s              PRINT   " "
.n              addq.w  #1,fd_cnt
                moveq   #0,d0
                move.b  v_fdtrk,d0
                bsr     fd_put2
                move.l  (sp)+,d0
                rts

; fd_put2: D0 as at least 2 decimal digits
fd_put2:
                andi.l  #$FF,d0
                cmpi.b  #10,d0
                bhs     putdec
                PRINT   "0"
                bra     putdec

; fd_putdec7: D0.L right-aligned in 7 columns
fd_putdec7:
                movem.l d0-d1/a0,-(sp)
                lea     .pw(pc),a0
                moveq   #6-1,d1
.c              cmp.l   (a0)+,d0
                bhs     .p
                bsr     putspace
                dbra    d1,.c
.p              movem.l (sp)+,d0-d1/a0
                bra     putdec
.pw             dc.l    1000000,100000,10000,1000,100,10

; fd_drvname: "Drive n (SELm): "
fd_drvname:
                PRINT   "Drive "
                moveq   #0,d0
                move.b  v_fdrive,d0
                bsr     putdec
                PRINT   " (SEL"
                addq.b  #1,d0
                bsr     putdec
                PRINT   "): "
                rts

; fd_putrpm: "300 rpm (200.0 ms per turn)" from fd_period
fd_putrpm:
                move.l  #TICKS_PER_MIN,d0
                move.w  fd_period,d1
                beq     .z
                divu.w  d1,d0
                bvs     .z
                andi.l  #$FFFF,d0
.z              bsr     putdec
                PRINT   " rpm ("
                move.w  fd_period,d0
                bsr     fd_putms
                PRINT   " per turn)"
                rts

; fd_putms: D0.W ticks as "nnn.n ms"
fd_putms:
                andi.l  #$FFFF,d0
                mulu.w  #88,d0                  ; microseconds
                addi.l  #50,d0
                divu.w  #100,d0                 ; tenths of ms (< 6553.5 ms)
                andi.l  #$FFFF,d0
                divu.w  #10,d0
                move.l  d0,d1
                andi.l  #$FFFF,d0
                bsr     putdec
                PRINT   "."
                swap    d1
                moveq   #0,d0
                move.w  d1,d0
                bsr     putdec
                PRINT   " ms"
                rts

; fd_poll_abort: between tracks: pick up Ctrl-C (mask is 7) and stop if seen
fd_poll_abort:
                bsr     rx_poll
                tst.b   v_abort
                bne     .ab
                rts
.ab             move.l  #FDE_ABORT,v_fderr
                bra     cmd_aborted             ; cmd_loop turns the drive off
                rts

; fd_fail: D0.W = error code: "Error: track nn: text", back to the prompt
fd_fail:
                ext.l   d0
                move.l  d0,v_fderr
                move.w  d0,d2
                bsr     crlf
                PRINT   "Error: track "
                moveq   #0,d0
                move.b  v_fdtrk,d0
                bsr     putdec
                PRINT   ": "
                bra     fd_fmsg
; fd_fail_nt: the same without a track number
fd_fail_nt:
                ext.l   d0
                move.l  d0,v_fderr
                move.w  d0,d2
                bsr     crlf
                PRINT   "Error: "
fd_fmsg:        lea     fd_errtab(pc),a0
                subq.w  #1,d2
                add.w   d2,d2
                adda.w  0(a0,d2.w),a0
                bsr     puts
                bsr     crlf
                bra     cmd_loop                ; (turns the drive off)

fd_errtab:      dc.w    fe1-fd_errtab,fe2-fd_errtab,fe3-fd_errtab,fe4-fd_errtab
                dc.w    fe5-fd_errtab,fe6-fd_errtab,fe7-fd_errtab,fe8-fd_errtab
                dc.w    fe9-fd_errtab,fe10-fd_errtab,fe11-fd_errtab,fe12-fd_errtab
                dc.w    fe13-fd_errtab
fe1             dc.b    "no index pulses (no disk, door open, wrong drive (DK n), drive not ready)",0
fe2             dc.b    "no data found (blank track or unreadable)",0
fe3             dc.b    "header CRC error",0
fe4             dc.b    "parity, framing or overrun error",0
fe5             dc.b    "data CRC error",0
fe6             dc.b    "the data ends early",0
fe7             dc.b    "the header names another track (seek error)",0
fe8             dc.b    "the track belongs to another file",0
fe9             dc.b    "the data read back differs from memory",0
fe10            dc.b    "track overflow: the index pulse came before the write ended",0
fe11            dc.b    "the disk is write-protected",0
fe12            dc.b    "not a MON68K track (unknown format)",0
fe13            dc.b    "no data mark after the header",0
                even

;------------------------------------------------------------ TRAP #15 API
; api_fdsave (16): A0 = start, A1 = end (inclusive), D1.W = first track,
;   D2 = address of an 8-byte space-padded name, or 0 (no name).
;   -> D0.L = 0, or an error code (the monitor has printed the message).
; api_fdload (17): D1.W = first track, A0 = destination (-1: the file's own
;   address), A1 = last address the file may fill (0: end of RAM).
;   -> D0.L = 0 or an error code; D1 = length, D2 = the address the file
;   was saved from, A0 = where it was loaded.
; Both print the same progress lines as DS/DL and leave the mask at 7
; while they run (the TRAP's RTE restores the caller's). An error ends up in cmd_loop,
; which sees v_fdapisp and comes back here through fd_api_bail.
api_fdsave:
                movem.l d1-d7/a0-a5,-(sp)
                move.l  sp,v_fdapisp
                st      v_inmon                 ; faults/Ctrl-C: handled as in a command
                moveq   #-1,d0
                move.l  d0,v_fderr
                bsr     fd_apitrk
                lea     fd_name,a2
                moveq   #8-1,d0
                tst.l   d2
                beq     .sp
                movea.l d2,a3
.cp             move.b  (a3)+,(a2)+
                dbra    d0,.cp
                bra     .go
.sp             move.b  #' ',(a2)+
                dbra    d0,.sp
.go             move.l  a0,d2
                move.l  a1,d3
                cmp.l   d2,d3
                blo     .rng
                bsr     fd_save
                bra     fd_apiok
.rng            ERROR   "the end address is below the start"

api_fdload:
                movem.l d1-d7/a0-a5,-(sp)
                move.l  sp,v_fdapisp
                st      v_inmon                 ; faults/Ctrl-C: handled as in a command
                moveq   #-1,d0
                move.l  d0,v_fderr
                bsr     fd_apitrk
                move.l  a0,fd_dest
                move.l  a1,d0
                beq     .top
                cmpi.l  #RAM_TOP-1,d0
                bls     .lim
.top            move.l  #RAM_TOP-1,d0
.lim            move.l  d0,fd_lim
                bsr     fd_load
                move.l  fd_flen,0(sp)           ; -> D1
                move.l  fd_fstart,d0
                move.l  d0,4(sp)                ; -> D2
                add.l   fd_loff,d0
                move.l  d0,7*4(sp)              ; -> A0
fd_apiok:       clr.l   v_fdapisp
                clr.b   v_inmon                 ; (the caller is a user program)
                movem.l (sp)+,d1-d7/a0-a5
                moveq   #0,d0
                rts

; fd_apitrk: D1.W = track -> fd_trk0 (or an error)
fd_apitrk:      cmpi.w  #FD_TRACKS,d1
                bhs     .bad
                move.b  d1,fd_trk0
                rts
.bad            ERROR   "track is 0-159 (80-159: side 1)"

; fd_api_bail: from cmd_loop: a floppy API call failed. Back to its caller
; with D0 = v_fderr.
fd_api_bail:
                movea.l v_fdapisp,sp
                clr.l   v_fdapisp
                clr.b   v_abort                 ; reported as FDE_ABORT instead
                clr.b   v_inmon
                bsr     fd_off
                move.l  v_fderr,d0
                movem.l (sp)+,d1-d7/a0-a5
                rts

;------------------------------------------------------------ drive control
; fd_on: set up the PIA and ACIA, select drive v_fdrive, load the head.
; Returns A4 = FD_BASE. Errors out if the card does not answer.
fd_on:
                lea     FD_BASE,a4
                st      v_fdon
                move.b  #ACIA_MRESET,FD_ACS(a4)
                move.b  #$04,FD_CRA(a4)         ; data registers
                move.b  #$04,FD_CRB(a4)
                move.b  FD_CRA(a4),d0           ; CRA bits 0-5 read back?
                andi.b  #$3F,d0
                cmpi.b  #$04,d0
                bne     .nocard
                move.b  #$FF,v_fdpa
                move.b  #$FF,v_fdpb             ; everything off
                bclr    #PB_SIDE,v_fdpb         ; side 0 until a seek says otherwise
                btst    #0,v_fdrive             ; drive 0 = Y3 = A 1, B 1 (SEL1)
                beq     .a
                bclr    #PA_SELA,v_fdpa
.a              btst    #1,v_fdrive
                beq     .b
                bclr    #PB_SELB,v_fdpb
.b              move.b  v_fdpa,FD_PRA(a4)       ; output values before directions
                move.b  v_fdpb,FD_PRB(a4)
                clr.b   FD_CRA(a4)
                clr.b   FD_CRB(a4)
                move.b  #$40,FD_PRA(a4)         ; DDRA: PA6 out
                move.b  #$FF,FD_PRB(a4)         ; DDRB: all out
                move.b  #$04,FD_CRA(a4)
                move.b  #$04,FD_CRB(a4)
                move.b  #ACIA_MODE,FD_ACS(a4)
                bclr    #PB_HLOAD,v_fdpb        ; head load enables the drive select
                bclr    #PB_MOTOR,v_fdpb        ; motor on (PB6 -> pin 16, if wired)
                move.b  v_fdpb,FD_PRB(a4)
                move.w  #T_SPINUP,d0            ; (covers the head load time too)
                bra     fd_ticks
.nocard         clr.b   v_fdon
                ERROR   "no floppy-disk card at $CC000 (the PIA does not answer)"

; fd_off: everything inactive (head unloaded, drive deselected, motor off,
; no write).
; Called by cmd_loop whenever v_fdon is set. All registers preserved.
fd_off:
                tst.b   v_fdon
                beq     .x
                move.l  a4,-(sp)
                lea     FD_BASE,a4
                move.b  #$FF,v_fdpb
                move.b  #$04,FD_CRB(a4)
                move.b  #$FF,FD_PRB(a4)
                move.b  #ACIA_MRESET,FD_ACS(a4)
                clr.b   v_fdon
                movea.l (sp)+,a4
.x              rts

; fd_begin: mask 7, drive on, measure the rotation (fd_period, fd_idxw)
fd_begin:
                move.w  #$2700,sr
                bsr     fd_on
                bsr     fd_index
                bcs     .no
                bsr     fd_index
                bcs     .no
                move.w  d0,fd_period
                move.w  d1,fd_idxw
                rts
.no             moveq   #FDE_NOIDX,d0
                bra     fd_fail_nt

; fd_txw: wait until the ACIA transmitter takes a byte (TDRE). Errors out
; if it never does (no transmit clock). Uses nothing.
fd_txw:
                move.l  d1,-(sp)
                move.w  #30000,d1
.w              btst    #AS_TDRE,FD_ACS(a4)
                dbne    d1,.w
                movem.l (sp)+,d1                ; (flags kept)
                beq     .dead
                rts
.dead           ERROR   "the floppy card's ACIA does not transmit (no 125 kHz clock?)"

; fd_ticks: wait D0.W (>= 1) ticks of 88 us. All registers preserved.
fd_ticks:
                move.l  d0,-(sp)
                subq.w  #1,d0
.l              bsr     fd_txw
                move.b  #$FF,FD_ACD(a4)
                dbra    d0,.l
                move.l  (sp)+,d0
                rts

; fd_index: wait for the next index pulse and return at its end.
; D0.L = ticks from the call to its start, D1.L = ticks during the pulse.
; Carry set if no pulse within 1 s.
fd_index:
                move.l  d2,-(sp)
                moveq   #0,d0
.h              bsr     .tk                     ; outside a pulse first
                btst    #PA_INDEX,FD_PRA(a4)
                beq     .h
.l              bsr     .tk
                btst    #PA_INDEX,FD_PRA(a4)
                bne     .l
                move.l  d0,d2                   ; start of the pulse
.e              bsr     .tk
                btst    #PA_INDEX,FD_PRA(a4)
                beq     .e
                move.l  d0,d1
                sub.l   d2,d1
                move.l  d2,d0
                move.l  (sp)+,d2
                andi.b  #$FE,ccr
                rts
.tk             btst    #AS_TDRE,FD_ACS(a4)
                beq     .tx
                move.b  #$FF,FD_ACD(a4)
                addq.l  #1,d0
                cmpi.l  #T_TIMEOUT,d0
                bhi     .to
.tx             rts
.to             addq.l  #4,sp                   ; drop .tk's return address
                move.l  (sp)+,d2
                ori.b   #1,ccr
                rts

; fd_step: one step pulse in the direction set in v_fdpb, then the step time
fd_step:
                move.l  d0,-(sp)
                move.b  v_fdpb,FD_PRB(a4)       ; direction first
                tst.b   FD_PRA(a4)
                bclr    #PB_STEP,v_fdpb
                move.b  v_fdpb,FD_PRB(a4)
                tst.b   FD_PRA(a4)              ; pulse of a few us
                tst.b   FD_PRA(a4)
                bset    #PB_STEP,v_fdpb
                move.b  v_fdpb,FD_PRB(a4)
                move.w  #T_STEP,d0
                bsr     fd_ticks
                move.l  (sp)+,d0
                rts

; fd_recal: step out to track 0. D0.L = steps taken.
fd_recal:
                move.l  d2,-(sp)
                bset    #PB_DIRIN,v_fdpb        ; high: out
                moveq   #0,d2
.l              btst    #PA_TRK0,FD_PRA(a4)
                beq     .t0
                cmpi.w  #90,d2
                bhs     .fail
                bsr     fd_step
                addq.w  #1,d2
                bra     .l
.t0             clr.b   v_fdtrk
                move.w  #T_SETTLE,d0
                bsr     fd_ticks
                move.l  d2,d0
                move.l  (sp)+,d2
                rts
.fail           ERROR   "track 0 not found after 90 steps out (drive, cable, drive select?)"

; fd_seek: move the head to track D0.B
; Tracks FD_CYLS and up are on side 1 (PB4 high).
fd_seek:
                movem.l d0-d2,-(sp)
                bclr    #PB_SIDE,v_fdpb         ; side 0
                cmpi.b  #FD_CYLS,d0
                blo     .s0
                bset    #PB_SIDE,v_fdpb         ; side 1
                subi.b  #FD_CYLS,d0             ; head position
.s0             move.b  v_fdpb,FD_PRB(a4)
                move.b  v_fdtrk,d2              ; where the head is now
                cmpi.b  #FD_CYLS,d2
                blo     .c
                subi.b  #FD_CYLS,d2
.c              move.b  d0,d1
                sub.b   d2,d1                   ; steps (signed)
                beq     .x
                bclr    #PB_DIRIN,v_fdpb        ; in
                tst.b   d1
                bpl     .go
                bset    #PB_DIRIN,v_fdpb        ; out
                neg.b   d1
.go             andi.w  #$FF,d1
                subq.w  #1,d1
.s              bsr     fd_step
                dbra    d1,.s
                move.w  #T_SETTLE,d0
                bsr     fd_ticks
.x              move.b  3(sp),v_fdtrk           ; low byte of the saved D0
                movem.l (sp)+,d0-d2
                rts

;------------------------------------------------------------ track I/O
; fd_write_track: write the record for fd_hdr with the data at A3, D6.W
; bytes, on the current track, starting at the next index pulse.
; Mask must be 7. Returns D0.W = 0 or an error code. Uses D0-D1, D5, D7,
; A2, A3, A5.
fd_write_track:
                btst    #PA_WPROT,FD_PRA(a4)
                bne     .ok
                moveq   #FDE_WP,d0
                rts
.ok             move.l  sp,fd_sp
                bsr     fd_index
                bcc     .idx
                moveq   #FDE_NOIDX,d0
                rts
.idx            bclr    #PB_WGATE,v_fdpb        ; write gate (and erase) on
                bclr    #PB_ERASE,v_fdpb
                move.b  v_fdpb,FD_PRB(a4)
                move.w  #FD_GAP-1,d1            ; idle line: lets the reader's ACIA sync
.g              tst.b   FD_PRA(a4)
                dbra    d1,.g
                lea     fd_crctab(pc),a5
                moveq   #-1,d7
                lea     fd_hdr,a2
                moveq   #FD_HDRLEN-1,d5
.h              move.b  (a2)+,d0
                bsr     fd_wb
                dbra    d5,.h
                bsr     fd_wcrc
                moveq   #FD_FILL-1,d5
.f              moveq   #-1,d0
                bsr     fd_wbn
                dbra    d5,.f
                move.b  #FD_DMARK,d0
                bsr     fd_wbn
                moveq   #-1,d7
                move.w  d6,d5
                subq.w  #1,d5
.d              move.b  (a3)+,d0
                bsr     fd_wb
                dbra    d5,.d
                bsr     fd_wcrc
                moveq   #3-1,d5                 ; tail: let the CRC leave the shift register
.t              moveq   #-1,d0
                bsr     fd_wbn
                dbra    d5,.t
                bsr     fd_txw
                bsr     fd_wgoff
                moveq   #0,d0
                rts

; fd_wcrc: send D7.W, high byte first
fd_wcrc:
                move.w  d7,d0
                lsr.w   #8,d0
                bsr     fd_wbn
                move.b  d7,d0
                bra     fd_wbn

; fd_wb: add D0.B to the CRC and send it. fd_wbn: send it only.
; If the index pulse comes first, the write gate goes off and
; fd_write_track returns D0.W = FDE_LONG (stack from fd_sp).
fd_wb:          FDCRC
fd_wbn:
.w              btst    #AS_TDRE,FD_ACS(a4)
                bne     .r
                btst    #PA_INDEX,FD_PRA(a4)
                bne     .w
                bsr     fd_wgoff
                movea.l fd_sp,sp
                moveq   #FDE_LONG,d0
                rts
.r              move.b  d0,FD_ACD(a4)
                rts

fd_wgoff:
                bset    #PB_WGATE,v_fdpb
                bset    #PB_ERASE,v_fdpb
                move.b  v_fdpb,FD_PRB(a4)
                rts

; fd_read_track: read the record on the current track (from the next index
; pulse) into fd_hdr. fd_mode 0: header only; 1: store the data at the
; header's address + fd_loff; 2: compare the data with memory there. In
; modes 1 and 2 the header must belong to the file in fd_fstart, fd_flen,
; fd_seq. Returns D0.W = 0 or an error code. Uses D0-D1, D5-D7, A2, A3, A5.
fd_read_track:
                move.l  sp,fd_sp
                bsr     fd_index
                bcc     .idx
                moveq   #FDE_NOIDX,d0
                rts
.idx            move.b  #ACIA_MRESET,FD_ACS(a4) ; drop whatever the receiver holds
                move.b  #ACIA_MODE,FD_ACS(a4)
                lea     fd_crctab(pc),a5
                lea     fd_magic(pc),a2
.s0             moveq   #0,d5
.s              bsr     fd_rbx                  ; find "M68" (errors ignored)
                cmp.b   0(a2,d5.w),d0
                beq     .m
                tst.w   d5
                beq     .s
                moveq   #0,d5
                cmp.b   (a2),d0
                bne     .s
.m              addq.w  #1,d5
                cmpi.w  #3,d5
                bne     .s
                ; header (no time to spare here: the next byte is already coming)
                move.w  #FD_MAGICCRC,d7         ; CRC of "M68"
                lea     fd_hdr+3,a3
                moveq   #FD_HDRLEN-3+2-1,d5     ; rest of the header and its CRC
.h              bsr     fd_rbx
                andi.b  #AS_ERRS,d1
                bne     .frame
                move.b  d0,(a3)+
                FDCRC
                dbra    d5,.h
                tst.w   d7
                bne     .hcrc
                cmpi.b  #1,fd_hdr+H_VER
                bne     .fmt
                move.b  fd_mode,d5
                bne     .data
                moveq   #0,d0
                rts
.data           ; check the header against the file before the data arrives
                move.b  fd_hdr+H_TRK,d0
                cmp.b   v_fdtrk,d0
                bne     .wtrk
                move.b  fd_hdr+H_SEQ,d0
                cmp.b   fd_seq,d0
                bne     .wfile
                move.l  fd_hdr+H_FSTART,d0
                cmp.l   fd_fstart,d0
                bne     .wfile
                move.l  fd_hdr+H_FLEN,d1
                cmp.l   fd_flen,d1
                bne     .wfile
                add.l   d0,d1                   ; file end + 1
                movea.l fd_hdr+H_TSTART,a3
                cmpa.l  d0,a3
                blo     .wfile
                moveq   #0,d6
                move.w  fd_hdr+H_TLEN,d6
                beq     .wfile
                move.l  a3,d0
                add.l   d6,d0
                cmp.l   d1,d0
                bhi     .wfile
                adda.l  fd_loff,a3              ; (0 for compare)
                ; skip the $FF fill up to the data mark
.fl             bsr     fd_rbx
                cmpi.b  #$FF,d0
                beq     .fl
                cmpi.b  #FD_DMARK,d0
                bne     .dmark
                andi.b  #AS_ERRS,d1
                bne     .frame
                moveq   #-1,d7
                move.w  d6,d5
                subq.w  #1,d5
                cmpi.b  #1,fd_mode
                bne     .cmp
                moveq   #0,d6                   ; (no differences when loading)
.dl             bsr     fd_rb
                move.b  d0,(a3)+
                FDCRC
                dbra    d5,.dl
                bra     .crc
.cmp            moveq   #0,d6                   ; differences
.cl             bsr     fd_rb
                cmp.b   (a3)+,d0
                beq     .ceq
                moveq   #1,d6
.ceq            FDCRC
                dbra    d5,.cl
.crc            bsr     fd_rb                   ; the data CRC
                FDCRC
                bsr     fd_rb
                FDCRC
                tst.w   d7
                bne     .dcrc
                tst.w   d6
                bne     .differ
                moveq   #0,d0
                rts
.frame          moveq   #FDE_FRAME,d0
                rts
.hcrc           moveq   #FDE_HCRC,d0
                rts
.fmt            moveq   #FDE_FMT,d0
                rts
.wtrk           moveq   #FDE_WTRK,d0
                rts
.wfile          moveq   #FDE_WFILE,d0
                rts
.dmark          moveq   #FDE_DMARK,d0
                rts
.dcrc           moveq   #FDE_DCRC,d0
                rts
.differ         moveq   #FDE_CMP,d0
                rts

; fd_rbx: next received byte in D0.B, status in D1.B. If the index pulse
; comes first, fd_read_track returns D0.W = FDE_NODATA (stack from fd_sp).
fd_rbx:
.w              move.b  FD_ACS(a4),d1
                btst    #AS_RDRF,d1
                bne     .r
                btst    #PA_INDEX,FD_PRA(a4)
                bne     .w
                movea.l fd_sp,sp
                moveq   #FDE_NODATA,d0
                rts
.r              move.b  FD_ACD(a4),d0
                rts

; fd_rb: like fd_rbx, but a receive error or the index pulse makes
; fd_read_track return FDE_FRAME or FDE_SHORT
fd_rb:
.w              move.b  FD_ACS(a4),d1
                btst    #AS_RDRF,d1
                bne     .r
                btst    #PA_INDEX,FD_PRA(a4)
                bne     .w
                movea.l fd_sp,sp
                moveq   #FDE_SHORT,d0
                rts
.r              move.b  FD_ACD(a4),d0
                andi.b  #AS_ERRS,d1
                bne     .e
                rts
.e              movea.l fd_sp,sp
                moveq   #FDE_FRAME,d0
                rts

fd_magic:       dc.b    "M68"
                even

; CRC-16/CCITT table (polynomial $1021)
fd_crctab:
                dc.w    $0000,$1021,$2042,$3063,$4084,$50A5,$60C6,$70E7
                dc.w    $8108,$9129,$A14A,$B16B,$C18C,$D1AD,$E1CE,$F1EF
                dc.w    $1231,$0210,$3273,$2252,$52B5,$4294,$72F7,$62D6
                dc.w    $9339,$8318,$B37B,$A35A,$D3BD,$C39C,$F3FF,$E3DE
                dc.w    $2462,$3443,$0420,$1401,$64E6,$74C7,$44A4,$5485
                dc.w    $A56A,$B54B,$8528,$9509,$E5EE,$F5CF,$C5AC,$D58D
                dc.w    $3653,$2672,$1611,$0630,$76D7,$66F6,$5695,$46B4
                dc.w    $B75B,$A77A,$9719,$8738,$F7DF,$E7FE,$D79D,$C7BC
                dc.w    $48C4,$58E5,$6886,$78A7,$0840,$1861,$2802,$3823
                dc.w    $C9CC,$D9ED,$E98E,$F9AF,$8948,$9969,$A90A,$B92B
                dc.w    $5AF5,$4AD4,$7AB7,$6A96,$1A71,$0A50,$3A33,$2A12
                dc.w    $DBFD,$CBDC,$FBBF,$EB9E,$9B79,$8B58,$BB3B,$AB1A
                dc.w    $6CA6,$7C87,$4CE4,$5CC5,$2C22,$3C03,$0C60,$1C41
                dc.w    $EDAE,$FD8F,$CDEC,$DDCD,$AD2A,$BD0B,$8D68,$9D49
                dc.w    $7E97,$6EB6,$5ED5,$4EF4,$3E13,$2E32,$1E51,$0E70
                dc.w    $FF9F,$EFBE,$DFDD,$CFFC,$BF1B,$AF3A,$9F59,$8F78
                dc.w    $9188,$81A9,$B1CA,$A1EB,$D10C,$C12D,$F14E,$E16F
                dc.w    $1080,$00A1,$30C2,$20E3,$5004,$4025,$7046,$6067
                dc.w    $83B9,$9398,$A3FB,$B3DA,$C33D,$D31C,$E37F,$F35E
                dc.w    $02B1,$1290,$22F3,$32D2,$4235,$5214,$6277,$7256
                dc.w    $B5EA,$A5CB,$95A8,$8589,$F56E,$E54F,$D52C,$C50D
                dc.w    $34E2,$24C3,$14A0,$0481,$7466,$6447,$5424,$4405
                dc.w    $A7DB,$B7FA,$8799,$97B8,$E75F,$F77E,$C71D,$D73C
                dc.w    $26D3,$36F2,$0691,$16B0,$6657,$7676,$4615,$5634
                dc.w    $D94C,$C96D,$F90E,$E92F,$99C8,$89E9,$B98A,$A9AB
                dc.w    $5844,$4865,$7806,$6827,$18C0,$08E1,$3882,$28A3
                dc.w    $CB7D,$DB5C,$EB3F,$FB1E,$8BF9,$9BD8,$ABBB,$BB9A
                dc.w    $4A75,$5A54,$6A37,$7A16,$0AF1,$1AD0,$2AB3,$3A92
                dc.w    $FD2E,$ED0F,$DD6C,$CD4D,$BDAA,$AD8B,$9DE8,$8DC9
                dc.w    $7C26,$6C07,$5C64,$4C45,$3CA2,$2C83,$1CE0,$0CC1
                dc.w    $EF1F,$FF3E,$CF5D,$DF7C,$AF9B,$BFBA,$8FD9,$9FF8
                dc.w    $6E17,$7E36,$4E55,$5E74,$2E93,$3EB2,$0ED1,$1EF0
