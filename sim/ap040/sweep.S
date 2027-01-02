| Fault sweep for a 68040. Contract: docs/m0/ap68040-acceptance.md.
| Each snippet runs at every position across a code page boundary, first with all pages mapped, then
| with chosen pages invalid or write-protected. The results must be the same. Runs in tb_ap040.sv and,
| for the reference, in QEMU's virt machine, where the device is plain memory.
        .equ PARAM,0x7F00               | first snippet, last snippet, cache mode, interrupts, more SR bits; the bench may set them
        .equ KSP,0x7E00
        .equ ROOT,0x10000
        .equ PTRS,0x10200
        .equ PT,0x10400
        .equ PHYS,0x20000               | eight test pages
        .equ LOG,0x18000                | failures, 32 bytes each
        .equ REC,0x100000               | results without faults, 512 bytes each
        .equ RECIDX,0x1C000             | snippet and position of each
        .equ DEV,0xF00000               | counts its reads
        .equ DEVN,0xF00800              | the count
        .equ DEVIRQ,0xF00804            | 1: interrupts at random times
        .equ DEVACK,0xF00808
        .equ DEVDONE,0xF0080C
        .equ CB,0x01009000              | boundaries between two pages of code, two data areas and the stack
        .equ AB,0x01011000
        .equ CD,0x01019000
        .equ SB,0x01021000
        .equ VDEV,0x01028000
        .equ PCODE,PHYS+0x1000
        .equ PAB,PHYS+0x3000
        .equ PCD,PHYS+0x5000
        .equ PSB,PHYS+0x7000
        .equ V,0x7000                   | variables
        .equ NRUN,V
        .equ NFAIL,V+4
        .equ NFLT,V+8                   | all faults
        .equ NIRQ,V+12
        .equ NREC,V+16
        .equ FAULTS,V+20                | in this run
        .equ SNIP,V+24
        .equ OFF,V+28
        .equ CFG,V+32
        .equ CONT,V+36
        .equ CSP,V+40
        .equ DEV0,V+44
        .equ CMODE,V+48
        .equ LAST,V+52
        .equ CODE,V+56                  | failure code of this run
        .equ WHERE,V+60
        .equ NWB,V+64                   | writebacks done
        .equ TWICE,V+68                 | runs that read the device more often than the run without faults
        .equ NTRACE,V+72
        .equ SNAP,0x7200                | results of this run
        .equ REF,0x7400
        .equ PATT,0x7600                | 3*128 bytes

        .text
        .globl start
vec:    .long KSP,start,berr
        .rept 6
        .long bad
        .endr
        .long trace
        .rept 18
        .long bad
        .endr
        .long irq                       | 28: level 4
        .rept 3
        .long bad
        .endr
        .long trap0
        .rept 223
        .long bad
        .endr

start:  move.w  #0x2700,%sr
        lea     KSP,%sp
        cinva   %bc
        moveq   #0,%d0
        movec   %d0,%vbr
        movec   %d0,%tc
        movec   %d0,%itt1
        movec   %d0,%dtt1
        lea     V,%a0
        move.w  #31,%d1
1:      clr.l   (%a0)+
        dbra    %d1,1b
        lea     PARAM,%a0
        move.l  4(%a0),LAST
        move.l  (%a0),SNIP
        move.l  8(%a0),%d0              | cache mode, in place for a descriptor
        move.l  %d0,CMODE
        or.l    #0xA000,%d0             | supervisor 00xxxxxx is not translated
        movec   %d0,%itt0
        movec   %d0,%dtt0
        lea     ROOT,%a0
        move.w  #0x13F,%d1
1:      clr.l   (%a0)+
        dbra    %d1,1b
        move.l  #PTRS+3,ROOT
        move.l  #PT+3,PTRS+4*0x40
        move.l  #ROOT,%d0
        movec   %d0,%urp
        movec   %d0,%srp
        pflusha
        move.l  #0x8000,%d0
        movec   %d0,%tc
        move.l  #0x80008000,%d0
        movec   %d0,%cacr
| pattern
        lea     PATT,%a0
        move.l  #0x1357BD31,%d0
        move.w  #95,%d1
1:      move.l  %d0,%d2
        lsl.l   #5,%d2
        eor.l   %d2,%d0
        move.l  %d0,%d2
        moveq   #15,%d3
        lsr.l   %d3,%d2
        eor.l   %d2,%d0
        move.l  %d0,(%a0)+
        dbra    %d1,1b
        move.l  #CD-3,PATT+64+40        | pointers for the indirect modes
        move.l  #AB-1,PATT+128+64-2
        move.l  #0x5A5A1234,DEV
        move.l  PARAM+12,DEVIRQ

snippet:
        clr.l   OFF
position:
        move.l  SNIP,%d0
        lea     (table,%d0.l*8),%a0
        move.l  (%a0),%a1               | the snippet
        move.w  4(%a0),%d1              | its length
        lea     PCODE-64,%a2
        move.w  #63,%d2
1:      move.w  #0x4E71,(%a2)+
        dbra    %d2,1b
        lea     PCODE,%a2
        sub.l   OFF,%a2
        lsr.w   #1,%d1
        subq.w  #1,%d1
1:      move.w  (%a1)+,(%a2)+
        dbra    %d1,1b
        cpusha  %bc
        clr.l   CFG
        bsr     run
        tst.l   CODE
        beq     1f
        move.l  #100,WHERE              | a run without missing pages failed
        bsr     fail
1:      lea     SNAP,%a0                | keep it as the reference
        lea     REF,%a1
        move.l  NREC,%d0
        lea     (RECIDX,%d0.l*8),%a2
        move.l  SNIP,(%a2)+
        move.l  OFF,(%a2)
        lsl.l   #8,%d0
        add.l   %d0,%d0
        lea     REC,%a2
        add.l   %d0,%a2
        move.w  #127,%d1
1:      move.l  (%a0),(%a1)+
        move.l  (%a0)+,(%a2)+
        dbra    %d1,1b
        addq.l  #1,NREC
        lea     configs,%a5
2:      move.l  (%a5)+,CFG
        beq     4f
        move.l  %a5,-(%sp)
        bsr     run
        tst.l   CODE
        bne     3f
        lea     SNAP,%a0
        lea     REF,%a1
        moveq   #0,%d0
1:      cmpi.w  #31,%d0
        beq     5f                      | device reads are counted, not compared
        move.l  (%a0,%d0.l*4),%d1
        cmp.l   (%a1,%d0.l*4),%d1
        bne     6f
5:      addq.l  #1,%d0
        cmpi.w  #128,%d0
        bne     1b
        move.l  SNAP+124,%d1
        cmp.l   REF+124,%d1
        beq     7f
        addq.l  #1,TWICE
        bra     7f
6:      move.l  #1,CODE
        move.l  %d0,WHERE
3:      bsr     fail
7:      move.l  (%sp)+,%a5
        bra     2b
4:      addq.l  #2,OFF
        move.l  SNIP,%d0
        lea     (table,%d0.l*8),%a0
        moveq   #0,%d1
        move.w  4(%a0),%d1
        cmp.l   OFF,%d1
        bcc     position
        addq.l  #1,SNIP
        move.l  SNIP,%d0
        cmp.l   LAST,%d0
        bhi     finish
        cmp.l   #NSNIP,%d0
        bcs     snippet
finish: clr.l   DEVIRQ
        cpusha  %bc
        move.l  #1,DEVDONE
        bra     .

fail:   move.l  NFAIL,%d0
        addq.l  #1,NFAIL
        cmpi.l  #255,%d0
        bhi     1f
        lsl.l   #5,%d0
        lea     LOG,%a0
        add.l   %d0,%a0
        move.l  SNIP,(%a0)+
        move.l  OFF,(%a0)+
        move.l  CFG,(%a0)+
        move.l  CODE,(%a0)+
        move.l  WHERE,%d1
        move.l  %d1,(%a0)+
        move.l  FAULTS,(%a0)+
        cmpi.l  #127,%d1
        bhi     1f
        move.l  (REF,%d1.l*4),(%a0)+
        move.l  (SNAP,%d1.l*4),(%a0)+
1:      rts

| One run. CFG has two bits per page: 1 invalid, 2 write-protected.
run:    movem.l %d0-%a6,-(%sp)
        addq.l  #1,NRUN
        clr.l   CODE
        clr.l   FAULTS
        move.l  #run9,CONT
        lea     PATT,%a0
        lea     PAB-64,%a1
        bsr     fill
        lea     PCD-64,%a1
        bsr     fill
        lea     PSB-64,%a1
        bsr     fill
        move.l  CFG,%d0
        moveq   #0,%d1
1:      bsr     goodpte
        move.l  %d0,%d3
        and.l   #3,%d3
        beq     3f
        cmpi.w  #1,%d3
        bne     2f
        moveq   #0,%d2
        bra     3f
2:      or.w    #4,%d2
3:      move.l  %d2,(%a0)
        lsr.l   #2,%d0
        addq.l  #1,%d1
        cmpi.w  #9,%d1
        bne     1b
        pflusha
        move.l  DEVN,DEV0
        fmove.l #0,%fpcr
        fmove.l #0,%fpsr
        fmovem.x fpinit,%fp0-%fp3
        move.l  SNIP,%d0
        lea     (table,%d0.l*8),%a0
        moveq   #1,%d1
        movec   %d1,%sfc
        movec   %d1,%dfc
        lea     SB+4,%a1
        move.l  %a1,%usp
        move.l  %sp,CSP
        clr.w   -(%sp)
        move.l  #CB,%d1
        sub.l   OFF,%d1
        move.l  %d1,-(%sp)
        move.w  6(%a0),%d1              | status register
        or.w    PARAM+18,%d1
        move.w  %d1,-(%sp)
        movem.l regs,%d0-%a6
        rte
run9:   move.w  #0x2700,%sr
        move.l  CSP,%sp
        move.l  DEVN,%d0
        sub.l   DEV0,%d0
        move.l  %d0,SNAP+124
        moveq   #0,%d0                  | modified bits
        moveq   #0,%d1
1:      bsr     goodpte
        move.l  (%a0),%d2
        btst    #4,%d2
        beq     2f
        bset    %d1,%d0
2:      addq.l  #1,%d1
        cmpi.w  #8,%d1
        bne     1b
        move.l  %d0,SNAP+120
        lea     SNAP+128,%a1
        lea     PAB-64,%a0
        bsr     fill
        lea     PCD-64,%a0
        bsr     fill
        lea     PSB-64,%a0
        bsr     fill
        movem.l (%sp)+,%d0-%a6
        rts
fill:   moveq   #31,%d7
1:      move.l  (%a0)+,(%a1)+
        dbra    %d7,1b
        rts
| page number d1: address of its descriptor in a0, the good descriptor in d2; other registers kept
goodpte:
        movem.l %d1/%d3,-(%sp)
        move.l  %d1,%d3
        lsr.l   #1,%d3
        addq.l  #1,%d3
        lsl.l   #3,%d3                  | 8, 16, 24, 32, 40
        btst    #0,%d1
        beq     1f
        addq.l  #1,%d3
1:      lea     (PT,%d3.l*4),%a0
        cmpi.w  #8,%d1
        beq     2f
        moveq   #12,%d3
        lsl.l   %d3,%d1
        add.l   #PHYS+1,%d1
        move.l  %d1,%d2
        or.l    CMODE,%d2
        bra     3f
2:      move.l  #DEV+0x41,%d2
3:      movem.l (%sp)+,%d1/%d3
        rts

trap0:  move.w  #0x2700,%sr
        movem.l %d0-%a6,SNAP
        move.l  %usp,%a0
        move.l  %a0,SNAP+60
        move.l  CSP,%d0
        subq.l  #8,%d0
        sub.l   %sp,%d0                 | 0, or a wrong supervisor stack
        swap    %d0
        move.w  (%sp),%d0
        and.w   #0x7FFF,%d0
        move.l  %d0,SNAP+64
        fmovem.x %fp0-%fp3,SNAP+72
        fmove.l %fpsr,%d0
        move.l  %d0,SNAP+68
        move.l  CONT,%a0
        jmp     (%a0)

abort:  move.l  %d0,CODE                | a0 says where
        move.l  %a0,WHERE
        move.l  CONT,%a0
        jmp     (%a0)

bad:    move.w  #0x2700,%sr
        moveq   #0,%d0
        move.w  6(%sp),%d0
        or.l    #0xBAD0000,%d0
        move.l  2(%sp),%a0
        bra     abort

trace:  addq.l  #1,NTRACE
        rte

irq:    addq.l  #1,NIRQ
        move.l  #1,DEVACK
        rte

| Access error. Maps the page and completes the writebacks as NetBSD 11.1's m68k_trap.c does.
berr:   movem.l %d0-%d4/%a0-%a2,-(%sp)
        movec   %sfc,%d0
        move.l  %d0,-(%sp)
        movec   %dfc,%d0
        move.l  %d0,-(%sp)
        lea     40(%sp),%a2             | the frame
        addq.l  #1,NFLT
        addq.l  #1,FAULTS
        move.l  20(%a2),%a0             | fault address
        move.l  #0xDEAD0001,%d0
        cmpi.l  #100,FAULTS
        bhi     abort
        move.l  #0xDEAD0002,%d0
        cmpi.w  #0x7008,6(%a2)
        bne     abort
        move.w  12(%a2),%d4             | SSW
        move.l  #0xDEAD0003,%d0
        btst    #10,%d4
        beq     abort                   | not from the MMU
        move.l  %a0,%d3
        btst    #11,%d4
        beq     1f
        add.l   #0xFFF,%d3              | second page of the access
        and.l   #0xFFFFF000,%d3
1:      moveq   #0,%d1
2:      bsr     goodpte
        move.l  %a0,%d0
        sub.l   #PT,%d0
        lsl.l   #8,%d0
        lsl.l   #2,%d0
        add.l   #0x01000000,%d0
        eor.l   %d3,%d0
        and.l   #0xFFFFF000,%d0
        beq     3f
        addq.l  #1,%d1
        cmpi.w  #9,%d1
        bne     2b
        move.l  #0xDEAD0004,%d0         | not one of our pages
        move.l  %d3,%a0
        bra     abort
3:      move.l  (%a0),%d0
        btst    #0,%d0
        beq     4f                      | invalid
        btst    #2,%d0
        beq     5f
        move.w  %d4,%d0
        and.w   #0x300,%d0
        cmpi.w  #0x100,%d0              | write, or locked read
        bne     4f
5:      move.l  #0xDEAD0005,%d0         | nothing was wrong with the page
        move.l  %d3,%a0
        bra     abort
4:      move.l  %d2,(%a0)
        move.l  %d3,%a0
        move.w  %d4,%d0
        and.l   #7,%d0
        movec   %d0,%dfc
        pflush  (%a0)
        move.w  %d4,%d0
        and.w   #0x118,%d0
        cmpi.w  #0x008,%d0
        bne     wb1
        addq.l  #1,NWB                  | MOVE16
        move.l  20(%a2),%d0
        and.l   #0xFFFFFFF0,%d0
        move.l  %d0,%a0
        move.l  44(%a2),%d0
        moves.l %d0,(%a0)+
        move.l  48(%a2),%d0
        moves.l %d0,(%a0)+
        move.l  52(%a2),%d0
        moves.l %d0,(%a0)+
        move.l  56(%a2),%d0
        moves.l %d0,(%a0)+
        bra     wb2
wb1:    move.w  18(%a2),%d1
        move.l  40(%a2),%a0
        move.l  44(%a2),%d0
        btst    #7,%d1
        beq     wb2
        move.l  %a0,%d2                 | data are in memory position
        and.w   #3,%d2
        lsl.w   #3,%d2
        rol.l   %d2,%d0
        btst    #5,%d1
        beq     1f
        rol.l   #8,%d0
1:      btst    #6,%d1
        beq     1f
        swap    %d0
1:      bsr     store
wb2:    move.w  16(%a2),%d1
        move.l  32(%a2),%a0
        move.l  36(%a2),%d0
        bsr     store
        move.w  14(%a2),%d1
        move.l  24(%a2),%a0
        move.l  28(%a2),%d0
        bsr     store
        move.l  (%sp)+,%d0
        movec   %d0,%dfc
        move.l  (%sp)+,%d0
        movec   %d0,%sfc
        movem.l (%sp)+,%d0-%d4/%a0-%a2
        rte
store:  btst    #7,%d1
        beq     9f
        addq.l  #1,NWB
        move.l  %d1,%d2
        and.l   #7,%d2
        movec   %d2,%dfc
        and.w   #0x60,%d1
        beq     3f
        cmpi.w  #0x20,%d1
        beq     1f
        cmpi.w  #0x40,%d1
        bne     9f
        moves.w %d0,(%a0)
        bra     9f
1:      moves.b %d0,(%a0)
        bra     9f
3:      moves.l %d0,(%a0)
9:      rts

        .align 4
regs:   .long 4,0x89ABCDEF,0x12345678,-3,0x13,0x7FFF8001,2,0xFFFFFFF0
        .long AB-2,CD-2,AB-18,CD+20,VDEV,AB,CD
fpinit: .long 0x3FFF0000,0xC90FDAA2,0x2168C235
        .long 0xC0010000,0xADF85458,0xA2BB4A9A
        .long 0x40080000,0x9A522B6A,0xE7D56000
        .long 0x3FFB0000,0xCCCCCCCC,0xCCCCCCCD
| pages: code 0 1, A B, C D, stack 0 1, device
        .macro cfg c0=0,c1=0,a=0,b=0,c=0,d=0,s0=0,s1=0,dev=0
        .long \c0+4*\c1+16*\a+64*\b+256*\c+1024*\d+4096*\s0+16384*\s1+65536*\dev
        .endm
configs:
        cfg     1
        cfg     0,1
        cfg     0,0,1
        cfg     0,0,0,1
        cfg     0,0,0,0,1
        cfg     0,0,0,0,0,1
        cfg     0,0,0,0,0,0,1
        cfg     0,0,0,0,0,0,0,1
        cfg     0,0,0,0,0,0,0,0,1
        cfg     0,0,2
        cfg     0,0,0,2
        cfg     0,0,0,0,2
        cfg     0,0,0,0,0,2
        cfg     0,0,0,0,0,0,2
        cfg     0,0,0,0,0,0,0,2
        cfg     1,1,1,1,1,1,1,1,1
        cfg     0,0,2,2,2,2,2,2
        cfg     0,1,2,1,1,2,2,1
        cfg     1,0,1,2,2,1,1,2,1
        .long 0

        .macro snip sr=0x10
        .pushsection .rodata
        .long 9f
        .word 8f-9f,\sr
        .popsection
9:
        .endm
        .macro done
        trap    #0
8:
        .endm
        .section .rodata
        .align 4
table:
        .text
        .include "snippets.inc"
        .section .rodata
        .equ NSNIP,(.-table)/8
        .section .param,"a"
        .long 0,999,0,0,0
