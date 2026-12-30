| Bring-up program for nano_system. Build with scripts/build-rom.sh.
| Map: docs/system/nano.md. Progress codes are the step numbers below; 40 is added on
| failure and 80 once everything passed.
        .equ SYS,0x40000000
        .equ PROG,6                     | from a5 = SYS
        .equ KEYS,12
        .equ CYCLES,0x40010000
        .equ TIMER,0x40010000
        .equ SERIAL,0x40020000
        .equ COUNTS,0x3010
        .equ VIDEO,0x40040000
        .equ WINDOW,0x44000000          | RAM again, untranslated for the kernel
        .equ ROOT,0x10000
        .equ FB,0x100000
        .equ RESULT,0x8000
        .equ FAULTS,0x3000
        .text
        .long 0xF000                    | stack
        .long start
start:  lea     SYS,%a5                 | a5 system registers, d4 progress, d7 short run
        moveq   #1,%d4                  | 1: memory
        move.w  %d4,PROG(%a5)
        move.w  KEYS(%a5),%d7
        move.l  #0x5a5a1234,0           | address lines
        moveq   #4,%d0
1:      movea.l %d0,%a0
        move.l  %d0,(%a0)
        add.l   %d0,%d0
        cmpi.l  #0x800000,%d0
        bne.s   1b
        moveq   #4,%d0
1:      movea.l %d0,%a0
        cmp.l   (%a0),%d0
        bne     fail
        add.l   %d0,%d0
        cmpi.l  #0x800000,%d0
        bne.s   1b
        cmpi.l  #0x5a5a1234,0
        bne     fail
        move.l  #0x800000,%d6           | whole memory, two inverse patterns, no stack
        tst.w   %d7
        bpl.s   1f
        move.l  #0x800,%d6
1:      move.l  #0x2d96c35a,%d5
pass:   suba.l  %a0,%a0
        lea     1f(%pc),%a6
        bra     fill
1:      suba.l  %a0,%a0
        lea     1f(%pc),%a6
        bra     verify
1:      not.l   %d5
        bmi.s   pass

        moveq   #2,%d4                  | 2: byte lanes and unaligned longs
        move.w  %d4,PROG(%a5)
        lea     0x2000,%a0
        move.l  #0x11223344,(%a0)
        move.l  #0x55667788,4(%a0)
        move.b  #0xaa,1(%a0)
        cmpi.l  #0x11aa3344,(%a0)
        bne     fail
        move.w  #0xbeef,2(%a0)
        cmpi.l  #0x11aabeef,(%a0)
        bne     fail
        move.l  #0xc1c2c3c4,3(%a0)
        cmpi.l  #0x11aabec1,(%a0)
        bne     fail
        cmpi.l  #0xc2c3c488,4(%a0)
        bne     fail
        move.l  1(%a0),%d0
        cmpi.l  #0xaabec1c2,%d0
        bne     fail

        moveq   #3,%d4                  | 3: vectors, tables, translation on
        move.w  %d4,PROG(%a5)
        suba.l  %a0,%a0
        lea     fail(%pc),%a1
        move.w  #255,%d0
1:      move.l  %a1,(%a0)+
        dbra    %d0,1b
        lea     fault(%pc),%a1
        move.l  %a1,8
        clr.l   FAULTS
        lea     ROOT,%a0
        move.w  #1023,%d0
1:      clr.l   (%a0)+
        dbra    %d0,1b
        move.l  #ROOT+0x1002,ROOT       | 000000
        move.l  #ROOT+0x2002,ROOT+4     | 400000
        moveq   #1,%d1
        move.w  #2047,%d0
        bsr     table
        clr.l   ROOT+0x1C00             | pages 300 and 301 start invalid
        clr.l   ROOT+0x1C04
        lea     crp_on(%pc),%a0             | PMOVE has no PC-relative form
        pmove   (%a0),%crp
        pmove   (%a0),%srp
        lea     tt0_on(%pc),%a0          | registers, ROM and the RAM window
        pmove   (%a0),%tt0
        lea     tc_on(%pc),%a0
        pmove   (%a0),%tc

        moveq   #4,%d4                  | 4: split store and fetch through faults
        move.w  %d4,PROG(%a5)
        move.l  #0x12345678,0x2FFFFE
        cmpi.l  #1,FAULTS
        bne     fail
        cmpi.l  #0x12345678,0x2FFFFE
        bne     fail
        cmpi.w  #0x5678,0x200000
        bne     fail
        cmpi.l  #0x200019,ROOT+0x1C00   | used and modified
        bne     fail
        move.l  #0x705b4e75,0x201000    | moveq #0x5b,%d0; rts
        moveq   #0,%d0
        jsr     0x301000
        cmpi.l  #0x5b,%d0
        bne     fail
        cmpi.l  #2,FAULTS
        bne     fail
        cmpi.l  #0x201009,ROOT+0x1C04   | used only
        bne     fail

        cmpi.l  #0x4e320001,(%a5)       | machine ID and version
        bne     fail
        movea.l %sp,%a3                 | bus errors: nothing there, byte write to a register
        move.l  #1f,8
        move.l  0x50000000,%d0
        bra     fail
1:      move.l  #1f,8
        move.b  %d4,PROG+1(%a5)
        bra     fail
1:      movea.l %a3,%sp
        cmpi.w  #4,PROG(%a5)
        bne     fail

        moveq   #8,%d4                  | 8: timer, serial port, interrupts, RESET
        move.w  %d4,PROG(%a5)
        lea     tick(%pc),%a0
        move.l  %a0,0x74
        lea     room(%pc),%a0
        move.l  %a0,0x78
        lea     TIMER,%a2
        lea     SERIAL,%a3
        lea     COUNTS,%a1              | ticks, serial interrupts
        clr.l   (%a1)
        move.l  #3000,8(%a2)
        move.w  #1,14(%a2)
        move.w  #2,4(%a3)               | the send FIFO has room
1:      btst    #0,13(%a2)
        beq.s   1b
        cmpi.w  #0x60,4(%a5)            | both are waiting
        bne     fail
        move.w  #0x2500,%sr             | lets only the serial port in
        nop
        cmpi.l  #1,(%a1)
        bne     fail
1:      move.w  #0x2700,%sr
        cmpi.w  #4,(%a1)
        beq.s   1f
        stop    #0x2000
        bra.s   1b
1:      btst    #1,13(%a2)              | none was missed
        bne     fail
        move.w  #1,4(%a3)
        reset
        tst.l   8(%a2)
        bne     fail
        tst.w   14(%a2)
        bne     fail
        tst.w   4(%a3)
        bne     fail
        lea     fail(%pc),%a0           | RAM is still at 0
        cmpa.l  0,%a0
        bne     fail
        lea     hello(%pc),%a0
1:      move.b  (%a0)+,%d0
        beq.s   1f
        move.w  %d0,(%a3)
        bra.s   1b
1:
        bsr     show
        moveq   #6,%d4                  | 6: measured loops
        move.w  %d4,PROG(%a5)
        lea     loops(%pc),%a0
        lea     0x4000,%a1
        moveq   #(loops_end-loops)/2-1,%d0
1:      move.w  (%a0)+,(%a1)+
        dbra    %d0,1b
        lea     RESULT,%a4
        bsr     loops                   | from ROM, translated
        jsr     0x4000                  | from SDRAM, translated
        lea     tc_off(%pc),%a0
        pmove   (%a0),%tc
        jsr     0x4000                  | from SDRAM, untranslated
        lea     tc_on(%pc),%a0
        pmove   (%a0),%tc

        movea.l #0x400000,%a3           | 7: test upper memory forever, watch keys
        moveq   #7,%d4
soak:   movea.l %a3,%a0
        move.l  %a3,%d6
        addi.l  #0x1000,%d6
        tst.w   %d7
        bpl.s   1f
        subi.l  #0xE00,%d6
1:      movea.l %a0,%a2
        lea     1f(%pc),%a6
        bra     fill
1:      movea.l %a2,%a0
        lea     1f(%pc),%a6
        bra     verify
1:      move.w  #0x87,PROG(%a5)
        movea.l %d6,%a3
        cmpi.l  #0x800000,%d6
        bne.s   1f
        movea.l #0x400000,%a3
        not.l   %d5
1:      btst    #0,SERIAL+3             | echo; Ctrl-R restarts the machine
        beq.s   1f
        move.w  SERIAL,%d0
        move.w  %d0,SERIAL
        cmpi.w  #18,%d0
        bne.s   1f
2:      btst    #2,SERIAL+3
        beq.s   2b
        move.w  #0x5253,8(%a5)
1:      move.w  KEYS(%a5),%d0
        eor.w   %d7,%d0
        andi.w  #3,%d0
        beq.s   soak
        move.w  KEYS(%a5),%d7
        bsr     show
        moveq   #7,%d4
        bra     soak

| Pattern (swapped address xor d5) + address, from a0 up to d6. Returns through a6.
fill:   move.l  %a0,%d0
        swap    %d0
        eor.l   %d5,%d0
        add.l   %a0,%d0
        move.l  %d0,(%a0)+
        cmpa.l  %d6,%a0
        bne.s   fill
        jmp     (%a6)
verify: move.l  %a0,%d0
        swap    %d0
        eor.l   %d5,%d0
        add.l   %a0,%d0
        cmp.l   (%a0)+,%d0
        bne.s   fail
        cmpa.l  %d6,%a0
        bne.s   verify
        jmp     (%a6)

table:  move.l  %d1,(%a0)+
        addi.l  #0x1000,%d1
        dbra    %d0,table
        rts

fail:   ori.w   #0x40,%d4
        move.w  %d4,SYS+PROG
1:      bra.s   1b

fault:  movem.l %d0/%a0,-(%sp)          | map page n to n - 0x100
        move.l  0x18(%sp),%d0
        andi.l  #0xfffff000,%d0
        movea.l %d0,%a0
        subi.l  #0x300000,%d0
        cmpi.l  #0x2000,%d0
        bcc.s   fail
        move.l  %a0,%d0
        lsr.l   #8,%d0
        lsr.l   #2,%d0
        lea     ROOT+0x1000,%a0
        adda.l  %d0,%a0
        lsl.l   #8,%d0
        lsl.l   #2,%d0
        subi.l  #0xFFFFF,%d0
        move.l  %d0,(%a0)
        pflusha
        addq.l  #1,FAULTS
        movem.l (%sp)+,%d0/%a0
        rte

| Gray bars, inverted every 32 lines. Mode and depth come from the keys in d7.
show:   moveq   #5,%d4
        move.w  %d4,PROG(%a5)
        lea     VIDEO,%a1
        clr.w   (%a1)
        moveq   #40,%d2                 | longs per line
        move.w  #720,%d3
        btst    #0,%d7
        beq.s   1f
        moveq   #35,%d2
        move.w  #832,%d3
1:      btst    #1,%d7
        beq.s   1f
        add.w   %d2,%d2
1:      tst.w   %d7
        bpl.s   1f
        moveq   #40,%d3
1:      subq.w  #1,%d2
        lea     WINDOW+FB,%a0
        moveq   #0,%d1                  | line
2:      moveq   #0,%d0                  | long
3:      move.w  %d0,%d6
        lsr.w   #3,%d6
        btst    #5,%d1
        beq.s   4f
        not.w   %d6
4:      andi.w  #3,%d6
        move.l  (bars,%pc,%d6.w*4),(%a0)+
        addq.w  #1,%d0
        cmp.w   %d2,%d0
        bls.s   3b
        addq.w  #1,%d1
        cmp.w   %d3,%d1
        bne.s   2b
        move.w  #FB/128,2(%a1)
        move.w  %d7,%d0
        andi.w  #3,%d0
        add.w   %d0,%d0
        move.w  %d0,(%a1)
        addq.w  #1,%d0
        move.w  %d0,(%a1)
        rts
tick:   addq.w  #1,(%a1)
        move.w  #1,12(%a2)
        rte
room:   addq.w  #1,2(%a1)
        clr.w   4(%a3)
        rte
hello:  .asciz  "nano68k\r\n"
        .balign 2
bars:   .long   0,0x55555555,0xaaaaaaaa,0xffffffff

| 256 passes each: empty loop, long store, long copy, call saving four registers. Cycle counts go to (a4)+.
loops:  lea     CYCLES,%a6
        move.w  #255,%d0
        move.l  (%a6),%d1
1:      dbra    %d0,1b
        move.l  (%a6),%d2
        sub.l   %d1,%d2
        move.l  %d2,(%a4)+
        lea     0x20000,%a0
        move.w  #255,%d0
        move.l  (%a6),%d1
1:      move.l  %d5,(%a0)+
        dbra    %d0,1b
        move.l  (%a6),%d2
        sub.l   %d1,%d2
        move.l  %d2,(%a4)+
        lea     0x20000,%a0
        lea     0x24000,%a1
        move.w  #255,%d0
        move.l  (%a6),%d1
1:      move.l  (%a0)+,(%a1)+
        dbra    %d0,1b
        move.l  (%a6),%d2
        sub.l   %d1,%d2
        move.l  %d2,(%a4)+
        move.w  #255,%d0
        move.l  (%a6),%d1
1:      bsr.s   2f
        dbra    %d0,1b
        move.l  (%a6),%d2
        sub.l   %d1,%d2
        move.l  %d2,(%a4)+
        rts
2:      movem.l %d2-%d3/%a0-%a1,-(%sp)
        move.l  20(%sp),%d2
        add.l   %d0,%d2
        movem.l (%sp)+,%d2-%d3/%a0-%a1
        rts
loops_end:
crp_on: .long   0x80000002,ROOT
tc_on:  .long   0x82c0aa00
tt0_on: .long   0x403f8543
tc_off: .long   0
