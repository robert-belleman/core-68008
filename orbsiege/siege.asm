;=============================================================================
; ORBITAL SIEGE - a fixed-shooter for the core68008 + Elektor VDU card
;
;   Original game in the classic "marching formation" style:
;   a formation of raiders marches sideways, steps down at the edges and
;   speeds up as it shrinks; shoot them from your cannon behind four
;   bunkers, dodge their bombs, pick off the bonus ship along the top.
;
;   Load with LO (orbsiege.s28), start with GO 1000.
;   Keys (serial console): A/J/<- left, D/L/-> right, S/K stop,
;   SPACE/W/I/up fire, P pause, Q quit. On the title screen: SPACE start,
;   F save the high scores to floppy, G load them, Q back to the monitor.
;
;   Hardware used:
;     VDU card video RAM $CD000-$CD7FF (80x24, start address 0), 6845 at
;     $CD800/$CD801 (all 16 registers set from crtc_tab at start, R10
;     cursor off while playing; INIT_CRTC=0 leaves R0-R9/R11 alone),
;     68681 counter/timer as a 50 Hz tick
;     (polled ISR bit 3, no interrupt). Console input via MON68K TRAP #15.
;
;   Assemble: vasmm68k_mot -m68000 -Fsrec -s28 -exec=start -o orbsiege.s28 siege.asm
;=============================================================================

                include "mon68k.inc"

;---------------------------------------------------------------- options
        ifnd INIT_CRTC
INIT_CRTC       equ     1               ; 1: program all 6845 registers from crtc_tab (0: leave them)
        endc
        ifnd HS_TRACK
HS_TRACK        equ     79              ; floppy track for the high-score file
        endc
CUR_EXIT        equ     $49             ; 6845 R10 written on exit (= crtc_tab R10)

;---------------------------------------------------------------- hardware
VRAM            equ     $CD000
CRTC_A          equ     $CD800
CRTC_D          equ     $CD801
DUART           equ     $F0000
D_ACR           equ     4
D_ISR           equ     5
D_CTUR          equ     6
D_CTLR          equ     7
D_START         equ     14
D_STOP          equ     15
D_IP            equ     13              ; input port (read)
BTN_LEFT        equ     2               ; buttons to GND on 68681 IP2-IP4 (J3 pins 9-11)
BTN_RIGHT       equ     3
BTN_FIRE        equ     4
BTN_MASK        equ     (1<<BTN_LEFT)|(1<<BTN_RIGHT)|(1<<BTN_FIRE)
ACR_MON         equ     $00             ; the monitor's ACR (baud set 1, C/T counter)
ACR_TIMER       equ     $70             ; baud set 1, C/T timer from X1/16 (230400 Hz)
TICK_N          equ     2304            ; 230400 / (2*2304) = 50 Hz counter-ready rate

;---------------------------------------------------------------- screen layout
COLS            equ     80
ROWS            equ     24
SCRSIZE         equ     COLS*ROWS
UFO_Y           equ     2
FORM_Y          equ     4               ; top row of the formation in wave 1
BUNK_Y          equ     17              ; bunkers: rows 17-18
PLY_Y           equ     21              ; player cannon
GND_Y           equ     22
INFO_Y          equ     23

NCOLS           equ     11
NROWS           equ     5
NENEMY          equ     NCOLS*NROWS
PITCH           equ     4               ; columns from one raider to the next
NBOMB           equ     8
NEXPL           equ     6

HK_TIMEOUT      equ     15              ; helper state is dropped after 0.3 s of silence
HOLD            equ     5               ; ticks a key press keeps the cannon moving
FIRST_DELAY     equ     6               ; ticks before a held key starts repeating
MOVE_DELAY      equ     2               ; ticks per column while moving
DEATH_T         equ     100
WAVE_T          equ     110
EXTRA_LIFE      equ     1500

;---------------------------------------------------------------- glyphs (VDU character ROM)
G_SPACE         equ     $20
G_SHOT          equ     $8B
G_GROUND        equ     $91
G_LIFE          equ     $F8
G_EXPL          equ     $BC

;---------------------------------------------------------------- variables (A5 based)
                rsreset
v_ticks         rs.l    1
v_seed          rs.l    1
v_score         rs.l    1
v_lives         rs.w    1
v_level         rs.w    1
v_px            rs.w    1
v_pdir          rs.w    1
v_phold         rs.w    1
v_pmovet        rs.w    1
v_pdead         rs.w    1
v_sx            rs.w    1
v_sy            rs.w    1
v_fx            rs.w    1
v_fy            rs.w    1
v_fdir          rs.w    1
v_fstep         rs.w    1
v_nalive        rs.w    1
v_bdelay        rs.w    1
v_ux            rs.w    1
v_udir          rs.w    1
v_ut            rs.w    1
v_utimer        rs.w    1
v_popt          rs.w    1
v_popx          rs.w    1
v_popy          rs.w    1
v_popv          rs.w    1
v_wavet         rs.w    1
v_overt         rs.w    1
v_msgt          rs.w    1
v_msg           rs.l    1
v_hspos         rs.w    1               ; high-score entry: table slot
v_hschr         rs.w    1               ;   and character position
v_shot          rs.b    1
v_ufo           rs.b    1
v_fframe        rs.b    1
v_movenow       rs.b    1
v_fire          rs.b    1
v_key           rs.b    1
v_esc           rs.b    1
v_paused        rs.b    1
v_invaded       rs.b    1
v_extra         rs.b    1
v_btn_en        rs.b    1               ; buttons found idle (high) at start
v_btn_old       rs.b    1               ; last button state (1 = pressed)
v_hk            rs.b    1               ; key state from the Mac helper (BTN_ bits)
v_hk_on         rs.b    1               ; helper seen: letters no longer steer
v_hk_t          rs.w    1               ; ticks until the helper state times out
v_alive         rs.b    NENEMY
                rs.b    1
v_bombs         rs.b    NBOMB*8         ; on.b kind.b x.w y.w t.w
v_expl          rs.b    NEXPL*8         ; t.w x.w y.w kind.w
v_bmap          rs.b    2*COLS
v_ldbuf         rs.b    256             ; floppy load buffer
v_scr           rs.b    SCRSIZE         ; frame being built
v_shadow        rs.b    SCRSIZE         ; what the video RAM holds
VARSIZE         rs.b    0
STACKSIZE       equ     2048            ; own supervisor stack after the variables

B_ON            equ     0
B_KIND          equ     1
B_X             equ     2
B_Y             equ     4
B_T             equ     6

;=============================================================================
                org     $1000

start:          lea     vars+VARSIZE+STACKSIZE,sp ; own stack: the caller's may sit anywhere
                lea     vars,a5
                move.l  a5,a0                   ; clear the variables
                move.w  #VARSIZE/2-1,d0
.clr            clr.w   (a0)+
                dbra    d0,.clr
                bsr     hw_init
                lea     banner(pc),a0
                MONCALL MON_PUTS
.main           bsr     title
                tst.w   d0
                bne.s   .quit
                bsr     game
                bsr     enter_hiscore
                bra.s   .main
.quit           bsr     hw_exit
                lea     byebye(pc),a0
                MONCALL MON_PUTS
                moveq   #0,d1
                movea.l #$80000,sp              ; leave the monitor's default SSP behind
                MONCALL MON_EXIT
                bra.s   .quit

;-----------------------------------------------------------------------------
; hardware set-up and restore
hw_init:
        ifne INIT_CRTC
                lea     crtc_tab(pc),a0
                moveq   #0,d1
.cr             move.b  d1,CRTC_A
                move.b  (a0)+,CRTC_D
                addq.b  #1,d1
                cmpi.b  #16,d1
                bne.s   .cr
        endc
                move.b  #10,CRTC_A              ; cursor off
                move.b  #$20,CRTC_D
                move.b  #12,CRTC_A              ; display starts at video RAM 0
                move.b  #0,CRTC_D
                move.b  #13,CRTC_A
                move.b  #0,CRTC_D
                lea     DUART,a0
                move.b  #TICK_N>>8,D_CTUR(a0)
                move.b  #TICK_N&255,D_CTLR(a0)
                move.b  #ACR_TIMER,D_ACR(a0)
                tst.b   D_START(a0)
                tst.b   D_STOP(a0)
                move.b  D_IP(a0),d0             ; buttons fitted and idle? (all high)
                andi.b  #BTN_MASK,d0
                cmpi.b  #BTN_MASK,d0
                seq     v_btn_en(a5)
                lea     v_shadow(a5),a0         ; force a full redraw
                move.w  #SCRSIZE/4-1,d0
                moveq   #-1,d1
.sh             move.l  d1,(a0)+
                dbra    d0,.sh
                rts

hw_exit:        move.b  #ACR_MON,DUART+D_ACR
                lea     VRAM,a0
                move.w  #SCRSIZE-1,d0
.c              move.b  #G_SPACE,(a0)+
                dbra    d0,.c
                move.b  #10,CRTC_A
                move.b  #CUR_EXIT,CRTC_D
                rts

; wait for the next 50 Hz tick
wait_tick:      btst    #3,DUART+D_ISR
                beq.s   wait_tick
                tst.b   DUART+D_STOP            ; clears ISR[3]
                addq.l  #1,v_ticks(a5)
                rts

;-----------------------------------------------------------------------------
; random numbers: xorshift32 -> D0.L (D1 destroyed)
rand:           move.l  v_seed(a5),d0
                bne.s   .ok
                move.l  #$2545F491,d0
.ok             move.l  d0,d1
                lsl.l   #8,d1
                lsl.l   #5,d1
                eor.l   d1,d0
                move.l  d0,d1
                swap    d1
                lsr.w   #1,d1
                andi.l  #$7FFF,d1
                eor.l   d1,d0
                move.l  d0,d1
                lsl.l   #5,d1
                eor.l   d1,d0
                move.l  d0,v_seed(a5)
                rts

; D0.W = random 0..D1.W-1 (D1 kept)
randn:          move.w  d1,-(sp)
                bsr     rand
                move.w  (sp)+,d1
                andi.l  #$FFFF,d0
                divu    d1,d0
                swap    d0
                ext.l   d0
                rts

;-----------------------------------------------------------------------------
; keyboard: read everything waiting on the console
poll_keys:      moveq   #MON_GETCNB,d0
                trap    #15
                tst.l   d0
                bmi.s   poll_buttons
                bsr     key_event
                bra.s   poll_keys

; push buttons on IP2-IP4 (low = pressed): real press and release
poll_buttons:   moveq   #0,d0
                tst.b   v_btn_en(a5)
                beq.s   .hk
                move.b  DUART+D_IP,d0
                not.b   d0
                andi.b  #BTN_MASK,d0            ; 1 = pressed
.hk             tst.w   v_hk_t(a5)              ; plus the helper's keys, until they time out
                beq.s   .hk0
                subq.w  #1,v_hk_t(a5)
                or.b    v_hk(a5),d0
                bra.s   .go
.hk0            clr.b   v_hk(a5)
.go             move.b  v_btn_old(a5),d2
                move.b  d0,v_btn_old(a5)
                btst    #BTN_FIRE,d0
                beq.s   .nf
                st      v_fire(a5)              ; held = fire whenever the shot is free
                btst    #BTN_FIRE,d2
                bne.s   .nf
                tst.b   v_hk_on(a5)             ; the helper sends a space itself
                bne.s   .nf
                move.b  #' ',v_key(a5)          ; a new press also starts the game
.nf             moveq   #-1,d1
                btst    #BTN_LEFT,d0
                bne.s   .mv
                moveq   #1,d1
                btst    #BTN_RIGHT,d0
                beq.s   .x
.mv             cmp.w   v_pdir(a5),d1           ; new press (or direction change): step now
                bne.s   .new
                tst.w   v_phold(a5)
                bne.s   .keep
.new            move.w  d1,v_pdir(a5)
                move.w  #FIRST_DELAY,v_pmovet(a5) ; a short press = one column
                st      v_movenow(a5)
.keep           move.w  #2,v_phold(a5)          ; keeps moving while held
.x              rts

key_event:      andi.w  #$FF,d0
                move.b  d0,d1                   ; %100xxx00: key state from orbkeys.py
                andi.b  #$E3,d1
                cmpi.b  #$80,d1
                bne.s   .notk
                andi.b  #BTN_MASK,d0
                move.b  d0,v_hk(a5)
                st      v_hk_on(a5)
                move.w  #HK_TIMEOUT,v_hk_t(a5)
                rts
.notk           move.b  v_esc(a5),d1
                beq.s   .norm
                cmpi.b  #1,d1
                bne.s   .csi
                clr.b   v_esc(a5)               ; after ESC
                cmpi.b  #'[',d0
                beq.s   .br
                cmpi.b  #'O',d0
                bne.s   .norm
.br             move.b  #2,v_esc(a5)
                rts
.csi            clr.b   v_esc(a5)               ; after ESC [
                cmpi.b  #'D',d0
                beq.s   .left
                cmpi.b  #'C',d0
                beq.s   .right
                cmpi.b  #'A',d0
                beq.s   .fire
                cmpi.b  #'B',d0
                beq.s   .stop
                rts
.norm           cmpi.b  #27,d0
                bne.s   .n1
                move.b  #1,v_esc(a5)
                rts
.n1             cmpi.b  #'a',d0
                blo.s   .n2
                cmpi.b  #'z',d0
                bhi.s   .n2
                subi.b  #32,d0
.n2             move.b  d0,v_key(a5)
                tst.b   v_hk_on(a5)             ; with the helper, keys are only text
                bne.s   .no
                lea     keys_left(pc),a0
                bsr.s   .in
                beq.s   .left
                lea     keys_right(pc),a0
                bsr.s   .in
                beq.s   .right
                lea     keys_fire(pc),a0
                bsr.s   .in
                beq.s   .fire
                lea     keys_stop(pc),a0
                bsr.s   .in
                beq.s   .stop
                rts
.in             move.b  (a0)+,d1                ; Z set if D0 is in the list at A0
                beq.s   .no
                cmp.b   d1,d0
                bne.s   .in
                rts
.no             moveq   #1,d1
                rts
.left           moveq   #-1,d1
                bra.s   press_dir
.right          moveq   #1,d1
                bra.s   press_dir
.fire           st      v_fire(a5)
                rts
.stop           clr.w   v_phold(a5)
                clr.b   v_movenow(a5)
                rts

; D1.W = direction. A tap moves one column; a held key (auto-repeat) keeps
; HOLD alive and moves every MOVE_DELAY ticks after FIRST_DELAY.
press_dir:      tst.w   v_phold(a5)
                beq.s   .new
                cmp.w   v_pdir(a5),d1
                bne.s   .new
                move.w  #HOLD,v_phold(a5)
                rts
.new            move.w  d1,v_pdir(a5)
                move.w  #HOLD,v_phold(a5)
                move.w  #FIRST_DELAY,v_pmovet(a5)
                st      v_movenow(a5)
                rts

keys_left:      dc.b    "AJ,4",0
keys_right:     dc.b    "DL.6",0
keys_fire:      dc.b    " WI8",0
keys_stop:      dc.b    "SK5",0
                even

;=============================================================================
; one game
game:           clr.l   v_score(a5)
                move.w  #3,v_lives(a5)
                move.w  #1,v_level(a5)
                clr.b   v_extra(a5)
                clr.b   v_paused(a5)
                clr.w   v_overt(a5)
                bsr     new_wave
.loop           bsr     wait_tick
                clr.b   v_key(a5)
                clr.b   v_fire(a5)
                bsr     poll_keys
                move.b  v_key(a5),d0
                cmpi.b  #'Q',d0
                bne.s   .np
                tst.w   v_overt(a5)
                bne.s   .np
                move.w  #1,v_lives(a5)          ; give up: lose the last life now
                move.w  #DEATH_T,v_pdead(a5)
                clr.b   v_paused(a5)
                clr.w   v_wavet(a5)
.np             cmpi.b  #'P',d0
                bne.s   .np2
                not.b   v_paused(a5)
.np2            tst.b   v_paused(a5)
                bne     .rend
                tst.w   v_overt(a5)             ; GAME OVER showing
                beq.s   .nover
                subq.w  #1,v_overt(a5)
                beq     .done
                bra     .rend
.nover          tst.w   v_wavet(a5)             ; GET READY showing
                beq.s   .play
                subq.w  #1,v_wavet(a5)
                bra     .rend
.play           bsr     tick_timers
                tst.w   v_pdead(a5)
                beq.s   .alive
                subq.w  #1,v_pdead(a5)
                bne     .rend
                subq.w  #1,v_lives(a5)
                beq.s   .over
                bsr     respawn
                bra     .rend
.over           move.w  #150,v_overt(a5)
                bra     .rend
.alive          bsr     move_player
                bsr     move_shot
                bsr     move_formation
                bsr     spawn_bomb
                bsr     move_bombs
                bsr     move_ufo
                tst.b   v_invaded(a5)
                beq.s   .ninv
                clr.b   v_invaded(a5)
                move.w  #1,v_lives(a5)          ; they landed: game over
                move.w  #DEATH_T,v_pdead(a5)
                bra.s   .rend
.ninv           tst.w   v_nalive(a5)
                bne.s   .rend
                addq.w  #1,v_level(a5)          ; wave cleared
                bsr     new_wave
.rend           bsr     render_game
                bra     .loop
.done           rts

; set up a wave: formation, bunkers, player
new_wave:       lea     v_alive(a5),a0
                moveq   #NENEMY-1,d0
.a              move.b  #1,(a0)+
                dbra    d0,.a
                move.w  #NENEMY,v_nalive(a5)
                move.w  v_level(a5),d0          ; start lower in later waves
                subq.w  #1,d0
                cmpi.w  #5,d0
                bls.s   .l
                moveq   #5,d0
.l              addi.w  #FORM_Y,d0
                move.w  d0,v_fy(a5)
                move.w  #(COLS-(NCOLS-1)*PITCH-2)/2,v_fx(a5)
                move.w  #1,v_fdir(a5)
                bsr     step_delay
                move.w  d0,v_fstep(a5)
                moveq   #4,d0                   ; bomb speed: ticks per row
                move.w  v_level(a5),d1
                lsr.w   #1,d1
                sub.w   d1,d0
                cmpi.w  #2,d0
                bge.s   .bd
                moveq   #2,d0
.bd             move.w  d0,v_bdelay(a5)
                bsr     build_bunkers
                clr.b   v_ufo(a5)
                move.w  #500,d1
                bsr     randn
                addi.w  #600,d0
                move.w  d0,v_utimer(a5)
                move.w  #WAVE_T,v_wavet(a5)
                clr.b   v_invaded(a5)
                lea     v_expl(a5),a0
                moveq   #NEXPL*8/2-1,d0
.e              clr.w   (a0)+
                dbra    d0,.e
                clr.w   v_popt(a5)
respawn:        move.w  #(COLS-3)/2,v_px(a5)
                clr.w   v_phold(a5)
                clr.b   v_movenow(a5)
                clr.w   v_pdead(a5)
                clr.b   v_shot(a5)
                lea     v_bombs(a5),a0
                moveq   #NBOMB-1,d0
.b              clr.b   B_ON(a0)
                addq.l  #8,a0
                dbra    d0,.b
                rts

build_bunkers:  lea     v_bmap(a5),a0
                move.w  #2*COLS/2-1,d0
.c              clr.w   (a0)+
                dbra    d0,.c
                lea     bunker_x(pc),a2
                moveq   #3,d2
.b              move.w  (a2)+,d0
                lea     v_bmap(a5),a0
                adda.w  d0,a0
                lea     bunker_shape(pc),a1
                moveq   #7,d1
.r0             move.b  (a1)+,(a0)+
                dbra    d1,.r0
                lea     COLS-8(a0),a0
                moveq   #7,d1
.r1             move.b  (a1)+,(a0)+
                dbra    d1,.r1
                dbra    d2,.b
                rts

; formation step delay in ticks -> D0.W: shrinks with the raiders left and
; the wave number
step_delay:     move.w  v_nalive(a5),d0
                add.w   d0,d0
                ext.l   d0
                divu    #5,d0
                addq.w  #2,d0
                mulu    #6,d0
                move.w  v_level(a5),d1
                addq.w  #5,d1
                divu    d1,d0
                cmpi.w  #2,d0
                bge.s   .x
                moveq   #2,d0
.x              rts

; count down explosions and the score pop-up
tick_timers:    lea     v_expl(a5),a0
                moveq   #NEXPL-1,d0
.e              tst.w   (a0)
                beq.s   .n
                subq.w  #1,(a0)
.n              addq.l  #8,a0
                dbra    d0,.e
                tst.w   v_popt(a5)
                beq.s   .x
                subq.w  #1,v_popt(a5)
.x              rts

; D0 = x, D1 = y, D2 = kind (0 raider, 1 bonus ship): start an explosion
add_expl:       lea     v_expl(a5),a0
                moveq   #NEXPL-1,d3
.f              tst.w   (a0)
                beq.s   .s
                addq.l  #8,a0
                dbra    d3,.f
                lea     -8(a0),a0               ; all busy: reuse the last
.s              move.w  #16,(a0)
                movem.w d0-d2,2(a0)
                rts

; D0.W = points
add_score:      andi.l  #$FFFF,d0
                add.l   d0,v_score(a5)
                tst.b   v_extra(a5)
                bne.s   .x
                cmpi.l  #EXTRA_LIFE,v_score(a5)
                blo.s   .x
                st      v_extra(a5)
                addq.w  #1,v_lives(a5)
.x              rts

;-----------------------------------------------------------------------------
move_player:    tst.b   v_movenow(a5)
                beq.s   .held
                clr.b   v_movenow(a5)
                bra.s   .step
.held           tst.w   v_phold(a5)
                beq.s   .fire
                subq.w  #1,v_phold(a5)
                subq.w  #1,v_pmovet(a5)
                bgt.s   .fire
                move.w  #MOVE_DELAY,v_pmovet(a5)
.step           move.w  v_px(a5),d0
                add.w   v_pdir(a5),d0
                bmi.s   .fire
                cmpi.w  #COLS-3,d0
                bgt.s   .fire
                move.w  d0,v_px(a5)
.fire           tst.b   v_fire(a5)
                beq.s   .x
                clr.b   v_fire(a5)
                tst.b   v_shot(a5)
                bne.s   .x
                st      v_shot(a5)
                move.w  v_px(a5),d0
                addq.w  #1,d0
                move.w  d0,v_sx(a5)
                move.w  #PLY_Y-1,v_sy(a5)
                bra     check_shot
.x              rts

move_shot:      tst.b   v_shot(a5)
                beq.s   .x
                subq.w  #1,v_sy(a5)
                cmpi.w  #1,v_sy(a5)
                blt.s   .off
                bra     check_shot
.off            clr.b   v_shot(a5)
.x              rts

; the shot is at (sx,sy): what did it hit?
check_shot:     movem.l d2-d4,-(sp)
                move.w  v_sx(a5),d0
                move.w  v_sy(a5),d1
                ; a raider?
                move.w  d1,d2
                sub.w   v_fy(a5),d2
                bmi.s   .ufo
                btst    #0,d2
                bne.s   .ufo
                lsr.w   #1,d2                   ; row
                cmpi.w  #NROWS,d2
                bhs.s   .ufo
                move.w  d0,d3
                sub.w   v_fx(a5),d3
                bmi.s   .ufo
                move.w  d3,d4
                andi.w  #PITCH-1,d4
                cmpi.w  #2,d4
                bhs.s   .ufo                    ; between two raiders
                lsr.w   #2,d3                   ; column
                cmpi.w  #NCOLS,d3
                bhs.s   .ufo
                move.w  d2,d4
                mulu    #NCOLS,d4
                add.w   d3,d4
                lea     v_alive(a5),a0
                tst.b   0(a0,d4.w)
                beq.s   .ufo
                clr.b   0(a0,d4.w)
                subq.w  #1,v_nalive(a5)
                clr.b   v_shot(a5)
                lea     row_type(pc),a0
                moveq   #0,d4
                move.b  0(a0,d2.w),d4
                add.w   d4,d4
                lea     type_pts(pc),a0
                move.w  0(a0,d4.w),d0
                bsr     add_score
                move.w  d3,d0                   ; explosion where the raider was
                lsl.w   #2,d0
                add.w   v_fx(a5),d0
                move.w  d2,d1
                add.w   d1,d1
                add.w   v_fy(a5),d1
                moveq   #0,d2
                bsr     add_expl
                bra     .x
.ufo            tst.b   v_ufo(a5)
                beq.s   .bunk
                cmpi.w  #UFO_Y,d1
                bne.s   .bunk
                move.w  d0,d2
                sub.w   v_ux(a5),d2
                cmpi.w  #1,d2
                bhi.s   .bunk                   ; unsigned: also catches -1
                clr.b   v_ufo(a5)
                clr.b   v_shot(a5)
                moveq   #8,d1
                bsr     randn
                add.w   d0,d0
                lea     ufo_pts(pc),a0
                move.w  0(a0,d0.w),d0
                move.w  d0,v_popv(a5)
                bsr     add_score
                move.w  v_ux(a5),d0
                move.w  d0,v_popx(a5)
                move.w  #UFO_Y,v_popy(a5)
                move.w  #75,v_popt(a5)
                moveq   #UFO_Y,d1
                moveq   #1,d2
                bsr     add_expl
                bra.s   .x
.bunk           bsr     bunker_at
                beq.s   .bomb
                bsr     damage
                clr.b   v_shot(a5)
                bra.s   .x
.bomb           lea     v_bombs(a5),a0          ; shot meets bomb: both go
                moveq   #NBOMB-1,d2
.bl             tst.b   B_ON(a0)
                beq.s   .bn
                cmp.w   B_X(a0),d0
                bne.s   .bn
                move.w  B_Y(a0),d3
                sub.w   d1,d3
                addq.w  #1,d3
                cmpi.w  #2,d3
                bhi.s   .bn
                clr.b   B_ON(a0)
                clr.b   v_shot(a5)
                bra.s   .x
.bn             addq.l  #8,a0
                dbra    d2,.bl
.x              movem.l (sp)+,d2-d4
                rts

; D0 = x, D1 = y -> A0 = bunker cell, Z clear if there is bunker there
bunker_at:      move.w  d1,d2
                subi.w  #BUNK_Y,d2
                cmpi.w  #1,d2
                bhi.s   .no
                cmpi.w  #COLS-1,d0
                bhi.s   .no
                lea     v_bmap(a5),a0
                mulu    #COLS,d2
                adda.w  d2,a0
                adda.w  d0,a0
                tst.b   (a0)
                rts
.no             moveq   #0,d2                   ; Z set
                rts

; A0 = bunker cell: crumble it one stage
damage:         cmpi.b  #5,(a0)
                blo.s   .s
                move.b  #2,(a0)                 ; corners are weaker
                rts
.s              subq.b  #1,(a0)
                rts

;-----------------------------------------------------------------------------
; the formation
move_formation: subq.w  #1,v_fstep(a5)
                bgt     .x
                bsr     step_delay
                move.w  d0,v_fstep(a5)
                not.b   v_fframe(a5)
                bsr     form_bounds             ; D2 min col, D3 max col, D4 max row
                tst.w   v_fdir(a5)
                bmi.s   .left
                move.w  d3,d1
                lsl.w   #2,d1
                add.w   v_fx(a5),d1
                addq.w  #2,d1
                cmpi.w  #COLS-1,d1
                bgt.s   .down
                addq.w  #1,v_fx(a5)
                bra.s   .after
.left           move.w  d2,d1
                lsl.w   #2,d1
                add.w   v_fx(a5),d1
                subq.w  #1,d1
                bmi.s   .down
                subq.w  #1,v_fx(a5)
                bra.s   .after
.down           neg.w   v_fdir(a5)
                addq.w  #1,v_fy(a5)
.after          move.w  d4,d1                   ; reached the cannon's row?
                add.w   d1,d1
                add.w   v_fy(a5),d1
                cmpi.w  #PLY_Y,d1
                blt.s   .eat
                st      v_invaded(a5)
.eat            lea     v_alive(a5),a1          ; raiders flatten the bunkers they touch
                moveq   #0,d5                   ; row
.er             move.w  d5,d1
                add.w   d1,d1
                add.w   v_fy(a5),d1
                move.w  d1,d2
                subi.w  #BUNK_Y,d2
                cmpi.w  #1,d2
                bhi.s   .skiprow
                mulu    #COLS,d2
                lea     v_bmap(a5),a2
                adda.w  d2,a2
                moveq   #0,d6
.ec             tst.b   (a1)+
                beq.s   .en
                move.w  d6,d0
                lsl.w   #2,d0
                add.w   v_fx(a5),d0
                clr.b   0(a2,d0.w)
                clr.b   1(a2,d0.w)
.en             addq.w  #1,d6
                cmpi.w  #NCOLS,d6
                blo.s   .ec
                bra.s   .nr
.skiprow        lea     NCOLS(a1),a1
.nr             addq.w  #1,d5
                cmpi.w  #NROWS,d5
                blo.s   .er
.x              rts

; -> D2 leftmost live column, D3 rightmost, D4 lowest live row
form_bounds:    moveq   #NCOLS,d2
                moveq   #-1,d3
                moveq   #-1,d4
                lea     v_alive(a5),a0
                moveq   #0,d5
.r              moveq   #0,d6
.c              tst.b   (a0)+
                beq.s   .n
                cmp.w   d6,d2
                ble.s   .1
                move.w  d6,d2
.1              cmp.w   d6,d3
                bge.s   .2
                move.w  d6,d3
.2              move.w  d5,d4
.n              addq.w  #1,d6
                cmpi.w  #NCOLS,d6
                blo.s   .c
                addq.w  #1,d5
                cmpi.w  #NROWS,d5
                blo.s   .r
                rts

;-----------------------------------------------------------------------------
; bombs
spawn_bomb:     lea     v_bombs(a5),a0          ; count the bombs falling
                moveq   #0,d2
                moveq   #NBOMB-1,d0
.cnt            tst.b   B_ON(a0)
                beq.s   .cn
                addq.w  #1,d2
.cn             addq.l  #8,a0
                dbra    d0,.cnt
                move.w  v_level(a5),d0          ; max = 2 + level/2, at most 6
                lsr.w   #1,d0
                addq.w  #2,d0
                cmpi.w  #6,d0
                bls.s   .m
                moveq   #6,d0
.m              cmp.w   d0,d2
                bhs     .x
                moveq   #127,d1                 ; chance per tick
                bsr     randn
                move.w  v_level(a5),d1
                add.w   d1,d1
                addq.w  #4,d1
                cmpi.w  #30,d1
                bls.s   .c
                moveq   #30,d1
.c              cmp.w   d1,d0
                bhs     .x
                moveq   #3,d1                   ; one in three aimed at the cannon
                bsr     randn
                tst.w   d0
                bne.s   .rnd
                move.w  v_px(a5),d3
                addq.w  #1,d3
                sub.w   v_fx(a5),d3
                bpl.s   .a1
                moveq   #0,d3
.a1             lsr.w   #2,d3
                cmpi.w  #NCOLS-1,d3
                bls.s   .col
                moveq   #NCOLS-1,d3
                bra.s   .col
.rnd            moveq   #NCOLS,d1
                bsr     randn
                move.w  d0,d3
.col            moveq   #NCOLS-1,d5             ; find a column with raiders
.fc             lea     v_alive+(NROWS-1)*NCOLS(a5),a0
                adda.w  d3,a0
                moveq   #NROWS-1,d4
.fr             tst.b   (a0)
                bne.s   .found
                lea     -NCOLS(a0),a0
                dbra    d4,.fr
                addq.w  #1,d3
                cmpi.w  #NCOLS,d3
                blo.s   .w
                moveq   #0,d3
.w              dbra    d5,.fc
                bra.s   .x
.found          move.w  d4,d1                   ; D3 col, D4 row
                add.w   d1,d1
                add.w   v_fy(a5),d1
                addq.w  #1,d1
                cmpi.w  #PLY_Y,d1
                bge.s   .x
                lea     v_bombs(a5),a0
                moveq   #NBOMB-1,d0
.ff             tst.b   B_ON(a0)
                beq.s   .free
                addq.l  #8,a0
                dbra    d0,.ff
                bra.s   .x
.free           move.w  d1,B_Y(a0)
                lsl.w   #2,d3
                add.w   v_fx(a5),d3
                move.l  a0,-(sp)
                bsr     rand
                movea.l (sp)+,a0
                move.w  d0,d1
                andi.w  #1,d1
                add.w   d1,d3
                move.w  d3,B_X(a0)
                lsr.w   #1,d0
                andi.b  #1,d0
                move.b  d0,B_KIND(a0)
                move.w  v_bdelay(a5),B_T(a0)
                st      B_ON(a0)
.x              rts

move_bombs:     lea     v_bombs(a5),a3
                moveq   #NBOMB-1,d7
.l              tst.b   B_ON(a3)
                beq     .n
                subq.w  #1,B_T(a3)
                bgt     .n
                move.w  v_bdelay(a5),B_T(a3)
                addq.w  #1,B_Y(a3)
                move.w  B_X(a3),d0
                move.w  B_Y(a3),d1
                cmpi.w  #GND_Y,d1
                bge.s   .off
                bsr     bunker_at
                beq.s   .p
                bsr     damage
                bra.s   .off
.p              cmpi.w  #PLY_Y,d1               ; the cannon?
                bne.s   .s
                move.w  d0,d2
                sub.w   v_px(a5),d2
                cmpi.w  #2,d2
                bhi.s   .s
        ifnd CHEAT                              ; test build: cannon cannot be hit
                move.w  #DEATH_T,v_pdead(a5)
                clr.b   v_shot(a5)
        endc
                bra.s   .off
.s              tst.b   v_shot(a5)              ; the shot?
                beq.s   .n
                cmp.w   v_sx(a5),d0
                bne.s   .n
                move.w  v_sy(a5),d2
                sub.w   d1,d2
                addq.w  #1,d2
                cmpi.w  #2,d2
                bhi.s   .n
                clr.b   v_shot(a5)
.off            clr.b   B_ON(a3)
.n              addq.l  #8,a3
                dbra    d7,.l
                rts

;-----------------------------------------------------------------------------
; the bonus ship
move_ufo:       tst.b   v_ufo(a5)
                bne.s   .move
                subq.w  #1,v_utimer(a5)
                bgt.s   .x
                move.w  #500,d1
                bsr     randn
                addi.w  #600,d0
                move.w  d0,v_utimer(a5)
                cmpi.w  #8,v_nalive(a5)
                blo.s   .x
                st      v_ufo(a5)
                move.w  #3,v_ut(a5)
                bsr     rand
                btst    #4,d0
                beq.s   .r2l
                clr.w   v_ux(a5)
                move.w  #1,v_udir(a5)
                rts
.r2l            move.w  #COLS-2,v_ux(a5)
                move.w  #-1,v_udir(a5)
                rts
.move           subq.w  #1,v_ut(a5)
                bgt.s   .x
                move.w  #3,v_ut(a5)
                move.w  v_ux(a5),d0
                add.w   v_udir(a5),d0
                bmi.s   .gone
                cmpi.w  #COLS-2,d0
                bgt.s   .gone
                move.w  d0,v_ux(a5)
.x              rts
.gone           clr.b   v_ufo(a5)
                rts

;=============================================================================
; drawing into the frame buffer
;   D0 = x, D1 = y -> A0 = address in v_scr
cell:           move.w  d1,-(sp)
                add.w   d1,d1
                lea     rowoff(pc),a0
                move.w  0(a0,d1.w),d1
                lea     v_scr(a5),a0
                adda.w  d1,a0
                adda.w  d0,a0
                move.w  (sp)+,d1
                rts

; D0 = x, D1 = y, D2.B = character (clipped)
putc:           cmpi.w  #COLS-1,d0
                bhi.s   .x
                cmpi.w  #ROWS-1,d1
                bhi.s   .x
                bsr.s   cell
                move.b  d2,(a0)
.x              rts

; D0 = x, D1 = y, A1 = NUL-terminated text
puts:           move.l  a1,-(sp)
                bsr.s   cell
.l              move.b  (a1)+,d2
                beq.s   .x
                move.b  d2,(a0)+
                bra.s   .l
.x              movea.l (sp)+,a1
                rts

; D1 = y, A1 = text: centred
putsc:          movea.l a1,a0
                moveq   #-1,d0
.l              addq.w  #1,d0
                tst.b   (a0)+
                bne.s   .l
                neg.w   d0
                addi.w  #COLS,d0
                lsr.w   #1,d0
                bra.s   puts

; D0 = x, D1 = y, D2.L = value, D3.W = digits (leading zeros)
putnum:         movem.l d0-d5/a0,-(sp)
                bsr.s   cell
                adda.w  d3,a0
                subq.w  #1,d3
.l              move.l  d2,d4                   ; 32-bit divide by 10
                clr.w   d4
                swap    d4
                divu    #10,d4
                move.w  d4,d5
                move.w  d2,d4
                divu    #10,d4
                swap    d5
                move.w  d4,d5
                swap    d4                      ; remainder
                addi.b  #'0',d4
                move.b  d4,-(a0)
                move.l  d5,d2
                dbra    d3,.l
                movem.l (sp)+,d0-d5/a0
                rts

cls_buf:        lea     v_scr(a5),a0
                move.l  #$20202020,d0
                move.w  #SCRSIZE/16-1,d1
.l              move.l  d0,(a0)+
                move.l  d0,(a0)+
                move.l  d0,(a0)+
                move.l  d0,(a0)+
                dbra    d1,.l
                rts

; copy the cells that changed to the video RAM
flush:          movem.l d2-d3/a2-a3,-(sp)
                lea     v_scr(a5),a0
                lea     v_shadow(a5),a1
                lea     VRAM-1,a2
                lea     v_scr(a5),a3
                move.w  #SCRSIZE/4-1,d1
.l              cmpm.l  (a0)+,(a1)+
                bne.s   .diff
.next           dbra    d1,.l
                movem.l (sp)+,d2-d3/a2-a3
                rts
.diff           subq.l  #4,a0
                subq.l  #4,a1
                moveq   #3,d2
.b              move.b  (a0)+,d0
                cmp.b   (a1)+,d0
                beq.s   .s
                move.b  d0,-1(a1)
                move.l  a0,d3
                sub.l   a3,d3
                move.b  d0,0(a2,d3.l)
.s              dbra    d2,.b
                bra.s   .next

; D0 = x, D1 = y, D2 = type (0-2), D3 = frame: draw a raider
draw_raider:    lsl.w   #2,d2
                add.w   d3,d3
                add.w   d3,d2
                lea     raider_gfx(pc),a1
                adda.w  d2,a1
                move.b  (a1)+,d2
                bsr     putc
                addq.w  #1,d0
                move.b  (a1),d2
                bra     putc

;-----------------------------------------------------------------------------
render_game:    bsr     cls_buf
                bsr     draw_status
                ; bunkers
                lea     v_bmap(a5),a2
                lea     v_scr+BUNK_Y*COLS(a5),a0
                lea     bunker_gfx(pc),a1
                moveq   #0,d2
                move.w  #2*COLS-1,d0
.bc             move.b  (a2)+,d2
                beq.s   .bn
                move.b  0(a1,d2.w),(a0)
.bn             addq.l  #1,a0
                dbra    d0,.bc
                ; ground and lives
                moveq   #0,d0
                moveq   #GND_Y,d1
                bsr     cell
                moveq   #COLS-1,d0
.g              move.b  #G_GROUND,(a0)+
                dbra    d0,.g
                moveq   #1,d0
                moveq   #INFO_Y,d1
                moveq   #0,d2
                move.w  v_lives(a5),d2
                moveq   #1,d3
                bsr     putnum
                moveq   #4,d0
                move.w  v_lives(a5),d4
                subq.w  #2,d4
                bmi.s   .nl
                move.b  #G_LIFE,d2
.li             bsr     putc
                addq.w  #2,d0
                cmpi.w  #24,d0
                bhs.s   .nl
                dbra    d4,.li
.nl             moveq   #42,d0
                lea     t_keys(pc),a1
                bsr     puts
                ; the formation
                lea     v_alive(a5),a2
                moveq   #0,d5                   ; row
.fr             move.w  v_fx(a5),d0
                move.w  d5,d1
                add.w   d1,d1
                add.w   v_fy(a5),d1
                cmpi.w  #ROWS-1,d1
                bhi.s   .fskip
                bsr     cell                    ; A0 = the row's first raider
                lea     row_type(pc),a1
                moveq   #0,d2
                move.b  0(a1,d5.w),d2
                lsl.w   #2,d2
                tst.b   v_fframe(a5)
                beq.s   .f0
                addq.w  #2,d2
.f0             lea     raider_gfx(pc),a1
                move.b  0(a1,d2.w),d3
                move.b  1(a1,d2.w),d4
                moveq   #NCOLS-1,d6
.fc             tst.b   (a2)+
                beq.s   .fn
                move.b  d3,(a0)
                move.b  d4,1(a0)
.fn             addq.l  #PITCH,a0
                dbra    d6,.fc
                bra.s   .fnr
.fskip          lea     NCOLS(a2),a2
.fnr            addq.w  #1,d5
                cmpi.w  #NROWS,d5
                blo.s   .fr
                ; bonus ship
                tst.b   v_ufo(a5)
                beq.s   .nu
                move.w  v_ux(a5),d0
                moveq   #UFO_Y,d1
                moveq   #3,d2
                moveq   #0,d3
                bsr     draw_raider
.nu             ; shot
                tst.b   v_shot(a5)
                beq.s   .ns
                move.w  v_sx(a5),d0
                move.w  v_sy(a5),d1
                move.b  #G_SHOT,d2
                bsr     putc
.ns             ; bombs
                lea     v_bombs(a5),a2
                moveq   #NBOMB-1,d7
.bb             tst.b   B_ON(a2)
                beq.s   .bx
                move.w  B_X(a2),d0
                move.w  B_Y(a2),d1
                moveq   #0,d2
                move.b  B_KIND(a2),d2
                add.w   d2,d2
                move.w  d1,d3
                andi.w  #1,d3
                add.w   d3,d2
                lea     bomb_gfx(pc),a1
                move.b  0(a1,d2.w),d2
                bsr     putc
.bx             addq.l  #8,a2
                dbra    d7,.bb
                ; explosions
                lea     v_expl(a5),a2
                moveq   #NEXPL-1,d7
.ex             tst.w   (a2)
                beq.s   .exn
                movem.w 2(a2),d0-d1
                move.w  (a2),d3
                lsr.w   #2,d3
                andi.w  #1,d3
                lea     expl_gfx(pc),a1
                move.b  0(a1,d3.w),d2
                bsr     putc
                addq.w  #1,d0
                bsr     putc
.exn            addq.l  #8,a2
                dbra    d7,.ex
                ; bonus points
                tst.w   v_popt(a5)
                beq.s   .np
                move.w  v_popx(a5),d0
                move.w  v_popy(a5),d1
                moveq   #0,d2
                move.w  v_popv(a5),d2
                moveq   #3,d3
                bsr     putnum
.np             ; the cannon
                move.w  v_px(a5),d0
                moveq   #PLY_Y,d1
                lea     player_gfx(pc),a1
                tst.w   v_pdead(a5)
                beq.s   .pl
                lea     dead_gfx(pc),a1
                move.w  v_pdead(a5),d2
                btst    #2,d2
                beq.s   .pl
                addq.l  #3,a1
.pl             move.b  (a1)+,d2
                bsr     putc
                addq.w  #1,d0
                move.b  (a1)+,d2
                bsr     putc
                addq.w  #1,d0
                move.b  (a1)+,d2
                bsr     putc
                ; messages
                tst.w   v_wavet(a5)
                beq.s   .nw
                lea     t_wave(pc),a1
                moveq   #14,d1
                bsr     putsc
                move.w  d0,d4
                moveq   #0,d2
                move.w  v_level(a5),d2
                move.w  d4,d0
                addq.w  #5,d0
                moveq   #14,d1
                moveq   #2,d3
                bsr     putnum
                lea     t_ready(pc),a1
                moveq   #15,d1
                bsr     putsc
.nw             tst.w   v_overt(a5)
                beq.s   .no
                lea     t_over(pc),a1
                moveq   #15,d1
                bsr     putsc
.no             tst.b   v_paused(a5)
                beq.s   .npa
                lea     t_paused(pc),a1
                moveq   #15,d1
                bsr     putsc
.npa            bra     flush

; score line (row 0)
draw_status:    moveq   #1,d0
                moveq   #0,d1
                lea     t_score(pc),a1
                bsr     puts
                moveq   #7,d0
                move.l  v_score(a5),d2
                moveq   #6,d3
                bsr     putnum
                moveq   #31,d0
                lea     t_hi(pc),a1
                bsr     puts
                move.l  hs_tab(pc),d2
                cmp.l   v_score(a5),d2
                bhs.s   .h
                move.l  v_score(a5),d2
.h              moveq   #42,d0
                moveq   #6,d3
                bsr     putnum
                tst.w   v_level(a5)
                beq.s   .x
                moveq   #71,d0
                lea     t_wavel(pc),a1
                bsr     puts
                moveq   #76,d0
                moveq   #0,d2
                move.w  v_level(a5),d2
                moveq   #2,d3
                bra     putnum
.x              rts

;=============================================================================
; title screen: -> D0 = 0 play, 1 quit
title:          clr.b   v_key(a5)
                clr.w   v_msgt(a5)
                clr.w   v_level(a5)
.l              bsr     wait_tick
                bsr     rand                    ; stir the generator while waiting
                clr.b   v_key(a5)
                bsr     poll_keys
                move.b  v_key(a5),d0
                cmpi.b  #' ',d0
                beq.s   .play
                cmpi.b  #13,d0
                beq.s   .play
                cmpi.b  #'Q',d0
                beq.s   .quit
                cmpi.b  #'F',d0
                bne.s   .nf
                bsr     hs_save
.nf             cmpi.b  #'G',d0
                bne.s   .ng
                bsr     hs_load
.ng             tst.w   v_msgt(a5)
                beq.s   .r
                subq.w  #1,v_msgt(a5)
.r              bsr     render_title
                bra.s   .l
.play           moveq   #0,d0
                rts
.quit           moveq   #1,d0
                rts

render_title:   bsr     cls_buf
                bsr     draw_status
                lea     t_title(pc),a1
                moveq   #2,d1
                bsr     putsc
                lea     t_sub(pc),a1
                moveq   #3,d1
                bsr     putsc
                ; points legend, animated
                move.l  v_ticks(a5),d3
                lsr.l   #5,d3
                andi.w  #1,d3
                moveq   #5,d6                   ; row
                lea     legend_types(pc),a3
                lea     t_legend(pc),a2
.lg             moveq   #31,d0
                move.w  d6,d1
                moveq   #0,d2
                move.b  (a3)+,d2
                move.w  d3,-(sp)
                cmpi.w  #3,d2
                bne.s   .lf
                moveq   #0,d3
.lf             bsr     draw_raider
                move.w  (sp)+,d3
                moveq   #35,d0
                move.w  d6,d1
                movea.l a2,a1
                bsr     puts
.ls             tst.b   (a2)+
                bne.s   .ls
                addq.w  #1,d6
                cmpi.w  #9,d6
                blo.s   .lg
                ; high-score table
                lea     t_best(pc),a1
                moveq   #10,d1
                bsr     putsc
                bsr     draw_table
                ; help
                lea     t_help1(pc),a1
                moveq   #20,d1
                bsr     putsc
                lea     t_help2(pc),a1
                moveq   #21,d1
                bsr     putsc
                lea     t_help3(pc),a1
                moveq   #22,d1
                bsr     putsc
                tst.w   v_msgt(a5)
                beq.s   .nm
                movea.l v_msg(a5),a1
                moveq   #23,d1
                bsr     putsc
.nm             bra     flush

; the table at rows 11-18
draw_table:     lea     hs_tab(pc),a2
                moveq   #11,d1
                moveq   #1,d4
.t              moveq   #32,d0
                moveq   #0,d2
                move.w  d4,d2
                moveq   #1,d3
                bsr     putnum
                moveq   #33,d0
                moveq   #'.',d2
                bsr     putc
                moveq   #36,d0
                move.l  (a2)+,d2
                moveq   #6,d3
                bsr     putnum
                moveq   #44,d0
                movea.l a2,a1
                bsr     puts
                addq.l  #4,a2
                addq.w  #1,d1
                addq.w  #1,d4
                cmpi.w  #8,d4
                bls.s   .t
                rts

;-----------------------------------------------------------------------------
; high scores
enter_hiscore:  lea     hs_tab(pc),a0           ; find the slot
                moveq   #0,d0
                move.l  v_score(a5),d1
                beq     .x
.f              cmp.l   (a0),d1
                bhi.s   .in
                addq.l  #8,a0
                addq.w  #1,d0
                cmpi.w  #8,d0
                blo.s   .f
                bra     .x
.in             move.w  d0,v_hspos(a5)
                lea     hs_tab+7*8(pc),a1       ; move the lower entries down
                moveq   #7,d2
                sub.w   d0,d2
                bra.s   .m1
.m              move.l  -8(a1),(a1)
                move.l  -4(a1),4(a1)
                subq.l  #8,a1
.m1             dbra    d2,.m
                move.l  d1,(a0)
                move.l  #'   '<<8,4(a0)
                clr.w   v_hschr(a5)
.l              bsr     wait_tick
                clr.b   v_key(a5)
                bsr     poll_keys
                lea     hs_tab(pc),a0
                move.w  v_hspos(a5),d0
                lsl.w   #3,d0
                lea     4(a0,d0.w),a0           ; the name
                move.w  v_hschr(a5),d1
                move.b  v_key(a5),d0
                beq.s   .r
                cmpi.b  #13,d0
                beq     .x
                cmpi.b  #8,d0
                beq.s   .bs
                cmpi.b  #127,d0
                beq.s   .bs
                cmpi.b  #' ',d0
                blo.s   .r
                cmpi.b  #'_',d0
                bhi.s   .r
                cmpi.w  #3,d1
                bhs.s   .r
                move.b  d0,0(a0,d1.w)
                addq.w  #1,v_hschr(a5)
                bra.s   .r
.bs             tst.w   d1
                beq.s   .r
                subq.w  #1,d1
                move.w  d1,v_hschr(a5)
                move.b  #' ',0(a0,d1.w)
.r              bsr     cls_buf
                bsr     draw_status
                lea     t_newhi(pc),a1
                moveq   #4,d1
                bsr     putsc
                lea     t_init(pc),a1
                moveq   #6,d1
                bsr     putsc
                lea     t_best(pc),a1
                moveq   #10,d1
                bsr     putsc
                bsr     draw_table
                move.w  v_hspos(a5),d1          ; blinking cursor under the name
                addi.w  #11,d1
                moveq   #44,d0
                add.w   v_hschr(a5),d0
                cmpi.w  #47,d0
                bhs.s   .nc
                move.l  v_ticks(a5),d2
                btst    #4,d2
                beq.s   .nc
                moveq   #'_',d2
                bsr     putc
.nc             bsr     flush
                bra     .l
.x              rts

; F on the title screen: save the table to the floppy
hs_save:        lea     hs_block(pc),a0
                lea     hs_end-1(pc),a1
                move.w  #HS_TRACK,d1
                lea     hs_name(pc),a2
                move.l  a2,d2
                MONCALL MON_FDSAVE
                lea     t_saved(pc),a1
                tst.l   d0
                beq.s   msg
                lea     t_fderr(pc),a1
                bra.s   msg

; G: load it back
hs_load:        lea     v_ldbuf(a5),a0
                lea     255(a0),a1
                move.w  #HS_TRACK,d1
                MONCALL MON_FDLOAD
                lea     t_fderr(pc),a1
                tst.l   d0
                bne.s   msg
                lea     t_badfile(pc),a1
                cmpi.l  #hs_end-hs_block,d1
                bne.s   msg
                lea     v_ldbuf(a5),a0
                cmpi.l  #'OSHS',(a0)
                bne.s   msg
                lea     hs_block(pc),a1
                moveq   #(hs_end-hs_block)/2-1,d0
.c              move.w  (a0)+,(a1)+
                dbra    d0,.c
                lea     t_loaded(pc),a1
msg:            move.l  a1,v_msg(a5)
                move.w  #200,v_msgt(a5)
                rts

;=============================================================================
; data
; raider graphics: 2 characters x 2 frames per type; type 3 = bonus ship
raider_gfx:     dc.b    $D3,$D6,$B4,$B5         ; type 0: horned crawler (30)
                dc.b    $EF,$ED,$EB,$EA         ; type 1: moth (20)
                dc.b    $A9,$AA,$AA,$A9         ; type 2: pulsar (10)
                dc.b    $D4,$D5,$D4,$D5         ; type 3: bonus ship
row_type:       dc.b    0,1,1,2,2
legend_types:   dc.b    3,0,1,2
                even
type_pts:       dc.w    30,20,10
ufo_pts:        dc.w    50,50,100,100,100,150,150,300
player_gfx:     dc.b    $B0,$D7,$B2
dead_gfx:       dc.b    $BC,$BB,$BC, $B7,$BC,$B8
expl_gfx:       dc.b    G_EXPL,'*'
bomb_gfx:       dc.b    $C8,$C9,$DB,$BC
; bunker states: 0 gone, 1 rubble, 2 half, 3 checkered, 4 solid, 5/6 corners
bunker_gfx:     dc.b    G_SPACE,'.',$B8,$BB,$A1,$B2,$B0
bunker_shape:   dc.b    6,4,4,4,4,4,4,5
                dc.b    4,4,4,0,0,4,4,4
                even
bunker_x:       dc.w    7,26,46,65
rowoff:
R               set     0
                rept    ROWS
                dc.w    R*COLS
R               set     R+1
                endr

        ifne INIT_CRTC
; 6845 R0-R15 for 80x24, 11 scan lines per row (Rob's tuned values,
; 2026-12-12, found with Basic/6845-tune.bas): frame 25 x 11 + 10 = 285 lines,
; vsync right after the text, 5 blank lines above it.
crtc_tab:       dc.b    $7F,$50,$62,$08,$18,$0A,$18,$18 ; R0-R7
                dc.b    $00,$0A,$49,$09,$00,$00,$00,$00 ; R8-R15
        endc

t_score:        dc.b    "SCORE",0
t_hi:           dc.b    "HIGH SCORE",0
t_wavel:        dc.b    "WAVE",0
t_keys:         dc.b    "A/D MOVE  SPACE FIRE  P PAUSE  Q QUIT",0
t_wave:         dc.b    "WAVE   ",0
t_ready:        dc.b    "GET READY",0
t_over:         dc.b    "G A M E   O V E R",0
t_paused:       dc.b    "- PAUSED -",0
t_title:        dc.b    $9E,$9E,$9E,"   O R B I T A L    S I E G E   ",$9E,$9E,$9E,0
t_sub:          dc.b    "a fixed-shooter for the 68008 and the Elektor VDU card",0
t_legend:       dc.b    "= ??? BONUS",0
                dc.b    "= 30 POINTS",0
                dc.b    "= 20 POINTS",0
                dc.b    "= 10 POINTS",0
t_best:         dc.b    "- BEST DEFENDERS -",0
t_help1:        dc.b    "SPACE START   A/J/<- LEFT   D/L/-> RIGHT   S STOP   SPACE/W FIRE",0
t_help2:        dc.b    "P PAUSE   Q QUIT   EXTRA CANNON AT 1500",0
t_help3:        dc.b    "F SAVE SCORES TO FLOPPY   G LOAD SCORES   Q (HERE) BACK TO THE MONITOR",0
t_newhi:        dc.b    "A NEW HIGH SCORE!",0
t_init:         dc.b    "TYPE YOUR INITIALS AND PRESS RETURN",0
t_saved:        dc.b    "SCORES SAVED",0
t_loaded:       dc.b    "SCORES LOADED",0
t_fderr:        dc.b    "FLOPPY ERROR - SEE THE CONSOLE",0
t_badfile:      dc.b    "THAT TRACK HOLDS NO SCORE FILE",0
banner:         dc.b    13,10,"ORBITAL SIEGE is running on the VDU screen.",13,10
                dc.b    "Keys: A/J or <- left, D/L or -> right, S stop, SPACE/W fire, P pause, Q quit.",13,10,0
byebye:         dc.b    "Thanks for defending the orbit.",13,10,0
hs_name:        dc.b    "ORBSIEGE"
                even

; high-score file (also what F saves and G loads)
hs_block:       dc.b    "OSHS"
hs_tab:         dc.l    3000
                dc.b    "ACE",0
                dc.l    2500
                dc.b    "ZAP",0
                dc.l    2000
                dc.b    "ORB",0
                dc.l    1500
                dc.b    "SKY",0
                dc.l    1000
                dc.b    "NOX",0
                dc.l    750
                dc.b    "RAY",0
                dc.l    500
                dc.b    "DOT",0
                dc.l    250
                dc.b    "JAX",0
hs_end:
                even
vars:                                           ; variables follow the program
