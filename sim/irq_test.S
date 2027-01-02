| Interrupts against faulting and restarted instructions. Runs in tb_fault.sv.
| First every level against every mask, then a user program whose pages are taken away
| or write-protected by interrupt handlers at random moments, as a busy kernel does.
| Contract: docs/system/nano.md, acceptance step 2.
        .equ DEV,0x40000000
        .equ STEP,DEV+10
        .equ IRQ_RATE,DEV+0x20          | 0 off, else one request per about N clocks
        .equ IRQ_ACK,DEV+0x22           | level to clear
        .equ IRQ_PEND,DEV+0x24
        .equ IRQ_NOW,DEV+0x28           | request this level
        .equ IRQ_SOON,DEV+0x2A          | the same 40 clocks later
        .equ RAISED,DEV+0x30            | requests so far, by level
        .equ SROOT,0x10000
        .equ SLOW,0x11000
        .equ UROOT,0x13000
        .equ ULOW,0x14000
        .equ BACK,0x15000               | what each user page should map to
        .equ CODE,0x1B000               | user 10000 and 11000
        .equ V,0xF800
        .equ SERVED,V
        .equ NFAULT,V+16
        .equ WHY,V+36                   | shown by the bench on failure
        .equ N,40

        .text
        .org    0
        .long   0xF000,start,pager
        .rept   22
        .long   fail
        .endr
        .rept   6                       | vectors 25 to 30
        .long   isr
        .endr
        .long   fail
        .long   done,userbad
        .org    0x400
        .macro  user page,phys
        move.l  #\phys+1,BACK+4*\page
        .endm

start:  move.w  #1,STEP                 | each level against each mask
        lea     V,%a0
        moveq   #15,%d0
1:      clr.l   (%a0)+
        dbra    %d0,1b
        moveq   #6,%d6                  | level
1:      moveq   #7,%d5                  | mask
2:      move.w  %d5,%d0
        lsl.w   #8,%d0
        ori.w   #0x2000,%d0
        move.w  %d0,%sr
        lea     SERVED,%a0
        move.w  (%a0,%d6.w*2),%d4
        move.w  %d6,IRQ_NOW
        nop
        nop
        nop
        cmp.w   %d5,%d6
        bls.s   3f
        addq.w  #1,%d4                  | above the mask: taken
3:      cmp.w   (%a0,%d6.w*2),%d4
        bne     fail
        cmp.w   %d5,%d6
        bhi.s   4f
        move.w  %d6,IRQ_ACK             | otherwise withdraw it
        nop
4:      dbra    %d5,2b
        subq.w  #1,%d6
        bne.s   1b

        move.w  #2,STEP                 | STOP sleeps until a high enough level
        move.w  #0x2300,%sr
        move.w  #3,IRQ_NOW
        move.w  SERVED+10,%d4
        move.w  #5,IRQ_SOON
        stop    #0x2300
        addq.w  #1,%d4
        cmp.w   SERVED+10,%d4
        bne     fail
        cmpi.w  #1<<3,IRQ_PEND
        bne     fail
        move.w  SERVED+6,%d4
        move.w  #0x2000,%sr
        nop
        addq.w  #1,%d4
        cmp.w   SERVED+6,%d4
        bne     fail

        move.w  #3,STEP
        lea     SLOW,%a0
        moveq   #0x19,%d1
        moveq   #31,%d0
1:      move.l  %d1,(%a0)+
        addi.l  #0x1000,%d1
        dbra    %d0,1b
        move.l  #SLOW+2,SROOT
        move.l  #ULOW+2,UROOT
        lea     BACK,%a0
        moveq   #63,%d0
1:      clr.l   (%a0)+
        dbra    %d0,1b
        user    0x10,CODE
        user    0x11,CODE+0x1000
        user    0x20,0x16000
        user    0x21,0x18000
        user    0x22,DEV
        user    0x23,0x17000
        user    0x24,0x1D000
        user    0x30,0x19000
        user    0x31,0x1A000
        lea     uprog,%a0
        lea     CODE+0xF40,%a1
        move.w  #(uprog_end-uprog)/2-1,%d0
1:      move.w  (%a0)+,(%a1)+
        dbra    %d0,1b
        lea     0x16000,%a0
        move.w  #0x7FF,%d0
1:      clr.l   (%a0)+                  | 16000 to 17FFF
        dbra    %d0,1b
        clr.l   0x18000
        clr.l   0x18004
        move.w  #0x5A5A,0x17000
        move.w  #0x6B6B,0x17002
        lea     srp_v,%a0
        pmove   (%a0),%srp
        lea     crp_v,%a0
        pmove   (%a0),%crp
        lea     tt0_v,%a0
        pmove   (%a0),%tt0
        lea     tc_v,%a0
        pmove   (%a0),%tc
        moveq   #1,%d0
        movec   %d0,%sfc
        movec   %d0,%dfc
        lea     0x31010,%a0
        move.l  %a0,%usp
        lea     SERVED,%a0              | step 1 also withdrew requests
        moveq   #7,%d0
1:      clr.w   (%a0)+
        dbra    %d0,1b
        move.w  #1200,IRQ_RATE          | the bench counts from here too
        clr.w   -(%sp)
        move.l  #0x10F40,-(%sp)
        clr.w   -(%sp)
        rte

done:   move.w  #0,IRQ_RATE                | trap #0: everything exactly once?
        move.w  #0x2000,%sr
1:      tst.w   IRQ_PEND
        bne.s   1b
        nop
        move.w  #0x2700,%sr
        lea     SERVED,%a0
        lea     RAISED,%a1
        moveq   #6,%d0
1:      move.w  %d0,WHY
        move.w  (%a0,%d0.w*2),%d1
        cmpi.w  #20,%d1                 | enough of each
        bcs     fail
        cmp.w   (%a1,%d0.w*2),%d1
        bne     fail
        subq.w  #1,%d0
        bne.s   1b
        move.w  #4,STEP
        move.w  #1,WHY
        cmpi.w  #0,0x16FFE
        bne     fail
        move.w  #2,WHY
        cmpi.w  #N,0x18000              | counter split over two pages
        bne     fail
        move.w  #3,WHY
        cmpi.l  #N,0x18004              | CAS counter
        bne     fail
        move.w  #4,WHY
        cmpi.w  #2*N,DEV+2              | device reads
        bne     fail
        move.w  #5,WHY
        cmpi.l  #2*N,NFAULT             | the test must have been a hard one
        bcs     fail
        move.w  #0x600D,STEP
        bra.s   .

userbad: move.w %d6,WHY                 | trap #1
fail:
        move.w  #0xBAD0,STEP
        bra.s   .

pager:  movem.l %d0-%d1/%a0-%a1,-(%sp)  | put a user page back
        addq.l  #1,NFAULT
        move.l  32(%sp),%d0
        btst    #0,26(%sp)              | data?
        bne.s   1f
        move.l  52(%sp),%d0
1:      movea.l %d0,%a0
        move.l  %d0,WHY
        moveq   #12,%d1
        lsr.l   %d1,%d0
        cmpi.l  #0x40,%d0
        bcc     fail
        lea     BACK,%a1
        move.l  (%a1,%d0.l*4),%d1
        beq     fail
        lea     ULOW,%a1
        move.l  %d1,(%a1,%d0.l*4)
        pflush  #0,#0,(%a0)
        movem.l (%sp)+,%d0-%d1/%a0-%a1
        rte

isr:    movem.l %d0-%d3/%a0-%a1,-(%sp)
        move.w  30(%sp),%d0             | vector offset
        move.w  %d0,%d1
        andi.w  #0xF000,%d1
        bne     fail
        lsr.w   #2,%d0
        subi.w  #24,%d0
        move.w  %sr,%d1
        lsr.w   #8,%d1
        andi.w  #7,%d1
        cmp.w   %d0,%d1                 | mask is raised to the level taken
        bne     fail
        lea     SERVED,%a0
        addq.w  #1,(%a0,%d0.w*2)
        moveq   #0,%d2
        move.w  (%a0,%d0.w*2),%d2
        move.w  %d0,IRQ_ACK
        cmpi.w  #3,STEP
        bne.s   9f
        cmpi.w  #5,%d0
        beq.s   9f
        cmpi.w  #2,%d0
        bne.s   1f
        lea     0x20FFE,%a0             | a handler that faults itself
        moves.l (%a0),%d1
        cmpi.l  #N,%d1
        bhi     fail
        bra.s   9f
1:      add.w   %d0,%d2                 | take a page, or its write permission
        divu.w  #9,%d2
        swap    %d2
        lea     pages,%a0
        moveq   #0,%d3
        move.b  (%a0,%d2.w),%d3
        moveq   #0,%d1
        cmpi.w  #1,%d0
        bne.s   2f
        lea     BACK,%a0
        move.l  (%a0,%d3.w*4),%d1
        addq.l  #4,%d1
2:      lea     ULOW,%a0
        move.l  %d1,(%a0,%d3.w*4)
        cmpi.w  #4,%d0
        beq.s   3f
        moveq   #12,%d1
        lsl.l   %d1,%d3
        movea.l %d3,%a0
        pflush  #0,#0,(%a0)
        bra.s   9f
3:      pflusha
9:      movem.l (%sp)+,%d0-%d3/%a0-%a1
        rte
pages:  .byte   0x10,0x11,0x20,0x21,0x22,0x23,0x24,0x30,0x31
        .balign 4
srp_v:  .long   0x80000202,SROOT
crp_v:  .long   0x80000002,UROOT
tc_v:   .long   0x82C0AA00
tt0_v:  .long   0x403F8543

| User program at 10F40, so that it crosses a page itself. d6 names the check.
        .macro  need n,cond
        b\cond  1f
        moveq   #\n,%d6
        trap    #1
1:
        .endm
uprog:  move.w  #N,%d7
uloop:  addq.l  #1,0x20FFE               | read-modify-write over two pages
        move.l  0x20FFE,%d5
        move.w  #N+1,%d0
        sub.w   %d7,%d0
        cmp.w   %d0,%d5
        need    1,eq
        lea     0x22FFE,%a0             | device register, then memory
        move.l  (%a0)+,%d1
        cmpi.w  #0x5A5A,%d1
        need    2,eq
        swap    %d1
        move.w  %d0,%d2
        add.w   %d2,%d2
        subq.w  #1,%d2
        cmp.w   %d2,%d1
        need    3,eq
        cmpa.l  #0x23002,%a0
        need    4,eq
        lea     0x22FFC,%a0             | the register in the middle
        movem.w (%a0)+,%d1-%d4
        addq.w  #1,%d0
        subq.w  #1,%d0
        add.w   %d0,%d0
        cmp.w   %d0,%d2
        need    5,eq
        cmpi.w  #0x6B6B,%d4
        need    6,eq
        cmpa.l  #0x23004,%a0
        need    7,eq
        move.l  %d5,%d0                 | stack over two pages
        lea     0x12345678,%a1
        lea     0x20FFE,%a2
        bsr     usub
        cmp.l   %d5,%d0
        need    8,eq
        cmpa.l  #0x12345678,%a1
        need    9,eq
        cmpa.l  #0x31010,%sp
        need    10,eq
        lea     0x23FFE,%a1             | memory to memory, both split
        move.l  (%a2)+,(%a1)+
        cmp.l   -(%a1),%d5
        need    11,eq
        cmpa.l  #0x21002,%a2
        need    12,eq
        cmpa.l  #0x23FFE,%a1
        need    13,eq
2:      move.l  0x21004,%d0             | atomic counter
        move.l  %d0,%d1
        addq.l  #1,%d1
        cas.l   %d0,%d1,0x21004
        bne.s   2b
        cmp.l   %d5,%d1
        need    14,eq
        move.l  %d5,%d0
        not.l   %d0
        bfins   %d0,0x23FFD{#4:#23}     | bit field over the boundary
        bfextu  0x23FFD{#4:#23},%d1
        eor.l   %d0,%d1
        andi.l  #0x7FFFFF,%d1
        need    15,eq
        subq.w  #1,%d7
        bne     uloop
        trap    #0
usub:   link    %a5,#-20
        movem.l %d0-%d7/%a0-%a4,-(%sp)
        move.l  %d5,-(%sp)
        addq.l  #1,(%sp)
        subq.l  #1,(%sp)
        cmp.l   (%sp)+,%d5
        need    16,eq
        moveq   #0,%d0
        moveq   #0,%d5
        suba.l  %a1,%a1
        movem.l (%sp)+,%d0-%d7/%a0-%a4
        unlk    %a5
        rts
uprog_end:
