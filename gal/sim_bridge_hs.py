# Clock-level simulation of the GAL2 bridge_hs.pld equations (8 MHz, 125 ns per clock).
# HS = RDY pulse train (64 us period), random window accesses; the CPU ends a cycle 2 clocks after DTACK.
# Run: python3 sim_bridge_hs.py
import random, sys
def run(hs_high_clk, n_access=20000, seed=1, period=512):
    rnd = random.Random(seed)
    Q0=Q1=PHI2=0; ABR=0; LE=0; JDTACK=1      # register outputs (active-high names as in .pld)
    JSEL=1; pending=0; t_start=None; ack_seen_at=None
    hs_phase = rnd.randrange(period)
    t=0; done=0; worst_wait=0; viol=[]; abuf_on_since=None; last_hs_fall=None; hs_prev=0
    abuf_starts_outside_hs=0; max_abuf_after_hsfall=0; le_without_abr=0; max_abuf_len=0
    gap=rnd.randrange(1,200); arm_without_rdy=[0]
    while done < n_access:
        hs = 1 if ((t+hs_phase) % period) < hs_high_clk else 0
        if hs_prev and not hs: last_hs_fall=t
        hs_prev=hs
        RDY=hs
        # combinational outputs before edge
        ABUF = (not JSEL) and ABR            # active (buffers on)
        if ABUF and abuf_on_since is None:
            abuf_on_since=t
            if not hs and not (last_hs_fall is not None and t==last_hs_fall): abuf_starts_outside_hs+=1
        if not ABUF and abuf_on_since is not None:
            max_abuf_len=max(max_abuf_len,t-abuf_on_since); abuf_on_since=None
        if ABUF and not hs and last_hs_fall is not None:
            max_abuf_after_hsfall=max(max_abuf_after_hsfall,t-last_hs_fall)
        # CPU side: start an access (JSEL low) at random times
        if JSEL and not pending:
            gap-=1
            if gap<=0: JSEL=0; pending=1; t_start=t
        # rising CLK edge: compute next register values from current values
        nQ0 = not Q0
        nQ1 = (Q1 and not Q0) or (not Q1 and Q0)
        nPHI2 = (PHI2 and not Q1) or (PHI2 and not Q0) or (not PHI2 and Q1 and Q0)
        nABR = (not JSEL and ABR) or (not JSEL and PHI2 and Q1 and Q0 and RDY) or (not JSEL and not PHI2 and not Q1 and RDY)
        nLE = (not JSEL and ABR and not PHI2 and Q1 and Q0 and JDTACK) or (LE and PHI2 and not Q1) or (LE and PHI2 and not Q0)
        nJDTACK_low = (LE and PHI2 and Q1 and Q0) or ((not JDTACK) and not JSEL)
        if nLE and not LE and not ABR: le_without_abr+=1
        if nABR and not ABR and not RDY: arm_without_rdy[0]+=1
        Q0,Q1,PHI2,ABR,LE = int(nQ0),int(nQ1),int(nPHI2),int(nABR),int(nLE)
        JDTACK = 0 if nJDTACK_low else 1
        t+=1
        # CPU sees DTACK low -> ends cycle 2 clocks later (AS high -> JSEL high)
        if pending and not JSEL and JDTACK==0:
            if ack_seen_at is None: ack_seen_at=t
            elif t-ack_seen_at>=2:
                worst_wait=max(worst_wait,t-t_start); JSEL=1; pending=0; ack_seen_at=None; done+=1
                gap=rnd.randrange(1,600)
        if pending and t-t_start>period*3: viol.append(('hang',t)); break
    return dict(hs_us=hs_high_clk/8, accesses=done, hangs=len(viol), 
                max_abuf_after_hs_fall_us=max_abuf_after_hsfall/8, max_abuf_on_us=max_abuf_len/8,
                le_without_abr=le_without_abr, armed_while_hs_low=arm_without_rdy[0], worst_wait_us=worst_wait/8)
for hs in (32, 16, 8):           # 4 us, 2 us, 1 us HS pulses
    for seed in (1,2,3):
        print(run(hs, seed=seed))
