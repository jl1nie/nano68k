| Boot program of the 138K. Build with scripts/build-rom040.sh. Contract: docs/system/m138k-devices.md, Boot ROM
| Code is position independent: it starts in the ROM and continues in a copy at the top of RAM.
| a3 serial port, a4 SD controller, a5 work area (top 64 KiB of RAM), a6 control, d7 progress code
        .equ ROM,0xFFFF0000
        .equ CTL,0xFF009000
        .equ PROG,0x20
        .equ TIMER,0xFF006000
        .equ PIC6,0xFF005000
        .equ SERIAL,0xFF020000
        .equ SD,0xFF021000
        .equ MAGIC,0x4E383438
        .equ BUF,0x400                  | in the work area: vectors at 0, then one block
        .equ TICKED,0x600
        .equ BYTES,0x604                | card takes byte addresses
        .equ CODE,0x2000
        .equ STACK,0x8000
        .equ AREA,0x10000
        .equ R1,0x340
        .equ R1B,0x740
        .equ R2,0x1C0
        .equ R3,0x40
        .equ READ,0x1800
| Every word from a1 to a2 gets its address, then the inverse. Uses a4, d1, d2; no RAM besides.
        .macro  words
        moveq   #0,%d2
2:      movea.l %a1,%a4
3:      move.l  %a4,%d1
        eor.l   %d2,%d1
        move.l  %d1,(%a4)+
        cmpa.l  %a2,%a4
        bne.s   3b
        movea.l %a1,%a4
3:      move.l  %a4,%d1
        eor.l   %d2,%d1
        cmp.l   (%a4)+,%d1
        bne     dead
        cmpa.l  %a2,%a4
        bne.s   3b
        not.l   %d2
        bne.s   2b
        .endm
        .text
base:   .long   0x1000
        .long   ROM+start-base
start:  move.w  #0x2700,%sr
        clr.l   CTL+0x24                | RAM instead of ROM at 0
        moveq   #0,%d0
        movec   %d0,%cacr
        cinva   %bc
        lea     CTL,%a6
        lea     SERIAL,%a3
        lea     SD,%a4
        lea     hello(%pc),%a0          | there is no stack yet
1:      move.b  (%a0)+,%d0
        beq.s   1f
2:      move.l  4(%a3),%d1
        btst    #1,%d1
        beq.s   2b
        move.l  %d0,(%a3)
        bra.s   1b

1:      moveq   #1,%d7                  | 1: RAM
        move.l  %d7,PROG(%a6)
        move.l  0x1C(%a6),%d6
        lea     badram(%pc),%a0
        movea.l %d6,%a5
        suba.l  #AREA,%a5
        movea.w #0,%a1                  | every address line: a word that names its place
        move.l  #0x5A5A1234,(%a1)
        moveq   #4,%d1
1:      movea.l %d1,%a1
        move.l  %d1,(%a1)
        add.l   %d1,%d1
        cmp.l   %d6,%d1
        bcs.s   1b
        movea.l #0x40000,%a1            | read twice the size of L2, so the words come from memory
        move.w  #8191,%d1
1:      tst.l   (%a1)
        lea     32(%a1),%a1
        dbra    %d1,1b
        movea.w #0,%a1
        cmpi.l  #0x5A5A1234,(%a1)
        bne     dead
        moveq   #4,%d1
1:      movea.l %d1,%a1
        cmp.l   (%a1),%d1
        bne     dead
        add.l   %d1,%d1
        cmp.l   %d6,%d1
        bcs.s   1b
        movea.l %a5,%a1                 | every word of the lower half of the work area
        lea     STACK(%a5),%a2
        words
        lea     SD,%a4

        moveq   #2,%d7                  | 2: move to RAM
        move.l  %d7,PROG(%a6)
        lea     STACK(%a5),%sp
        lea     base(%pc),%a0
        lea     CODE(%a5),%a1
        move.w  #(end-base)/4-1,%d0
1:      move.l  (%a0)+,(%a1)+
        dbra    %d0,1b
        jmp     CODE+moved-base(%a5)
moved:  lea     trap(%pc),%a0           | now pc-relative means RAM
        movea.l %a5,%a1
        move.w  #255,%d0
1:      move.l  %a0,(%a1)+
        dbra    %d0,1b
        lea     tick(%pc),%a0
        move.l  %a0,30*4(%a5)
        movec   %a5,%vbr
        move.l  #0x8000,%d0
        movec   %d0,%cacr

        move.l  0x28(%a6),%d0           | key 0: every word of the rest
        btst    #0,%d0
        beq.s   1f
        moveq   #1,%d7
        move.l  %d7,PROG(%a6)
        lea     alltext(%pc),%a0
        bsr     puts
        lea     badram(%pc),%a0
        movea.w #0,%a1
        movea.l %a5,%a2
        words
        lea     SD,%a4
1:
        moveq   #3,%d7                  | 3: an interrupt after a millisecond
        move.l  %d7,PROG(%a6)
        lea     TIMER,%a2
        clr.l   TICKED(%a5)
        move.l  (%a2),%d1
        move.l  4(%a2),%d2
        moveq   #0,%d0
        addi.l  #1000000,%d1
        addx.l  %d0,%d2
        moveq   #1,%d0
        move.l  %d0,0x10(%a2)
        move.l  %d0,PIC6+0x10
        move.l  %d2,12(%a2)
        move.l  %d1,8(%a2)
        move.w  #0x2000,%sr
        move.l  #4000000,%d0
        bsr     delay
        move.w  #0x2700,%sr
        clr.l   0x10(%a2)
        move.l  %d0,PIC6+8
        lea     noint(%pc),%a0
        cmpi.l  #1,TICKED(%a5)
        bne     dead

        moveq   #9,%d7                  | 9: card
        move.l  %d7,PROG(%a6)
        move.l  0x18(%a6),%d1
        move.l  %d1,%d0
        lsr.l   #2,%d0                  | half a second at full speed
        move.l  0x28(%a6),%d4           | bit 15: short run
        tst.w   %d4
        bpl.s   1f
        lsr.l   #7,%d0
1:      move.l  %d0,0x24(%a4)
        addi.l  #799999,%d1             | at most 400 kHz
        divu.w  #50000,%d1
        andi.l  #0xFFFF,%d1
        lsr.l   #4,%d1
        subq.l  #1,%d1
        lsl.l   #8,%d1
        ori.l   #4,%d1
        move.l  %d1,(%a4)
        move.l  #1000000,%d0
        bsr     delay
        moveq   #0,%d0
        moveq   #0,%d1
        bsr     command
        move.l  #8+R1,%d0               | version 2 answers this
        move.l  #0x1AA,%d1
        bsr     command
        move.l  #0x00300000,%d2         | 3.2 to 3.4 V
        tst.l   %d0
        bne.s   1f
        bset    #30,%d2                 | then offer block addresses
1:      move.l  #1000,%d3               | a second, at least
        tst.w   %d4
        bpl.s   1f
        moveq   #10,%d3
1:      move.l  #55+R1,%d0
        moveq   #0,%d1
        bsr     command
        lea     nocard(%pc),%a0
        btst    #2,%d0
        bne     dead
        move.l  #41+R3,%d0
        move.l  %d2,%d1
        bsr     command
        move.l  0x10(%a4),%d1
        bmi.s   1f
        move.l  #1000000,%d0
        bsr     delay
        subq.l  #1,%d3
        bne.s   1b
        lea     badcard(%pc),%a0
        bra     dead
1:      moveq   #0,%d0
        btst    #30,%d1
        seq     %d0
        move.l  %d0,BYTES(%a5)
        move.l  #2+R2,%d0
        moveq   #0,%d1
        bsr     must
        move.l  #3+R1,%d0
        bsr     must
        move.l  0x10(%a4),%d2
        clr.w   %d2
        move.l  #7+R1B,%d0
        move.l  %d2,%d1
        bsr     must
        move.l  #55+R1,%d0
        move.l  %d2,%d1
        bsr     must
        moveq   #2,%d1
        move.l  #6+R1,%d0
        bsr     must
        moveq   #5,%d1                  | four lines, half the CPU clock
        move.l  %d1,(%a4)
        move.l  #16+R1,%d0
        move.l  #512,%d1
        bsr     must

        moveq   #10,%d7                 | 10: header
        move.l  %d7,PROG(%a6)
        moveq   #8,%d1
        moveq   #1,%d2
        lea     BUF(%a5),%a2
        bsr     read
        lea     noimage(%pc),%a0
        cmpi.l  #MAGIC,(%a2)+
        bne     dead
        lea     badhead(%pc),%a0
        cmpi.l  #1,(%a2)+
        bne     dead
        movem.l (%a2),%d1-%d4           | load address, bytes in file, in memory, entry
        move.l  %d2,%d0
        or.l    %d3,%d0
        andi.l  #3,%d0
        bne     dead
        moveq   #15,%d0
        and.l   %d1,%d0
        bne     dead
        cmpi.l  #0x400,%d1
        bcs     dead
        tst.l   %d2
        beq     dead
        cmp.l   %d2,%d3
        bcs     dead
        move.l  %a5,%d5                 | room above the load address
        sub.l   %d1,%d5
        bcs     dead
        subi.l  #1024,%d5               | for records and the rest of the last block
        bcs     dead
        cmp.l   %d3,%d5
        bcs     dead
        btst    #0,%d4
        bne     dead
        sub.l   %d1,%d4
        bcs     dead
        cmp.l   %d2,%d4
        bcc     dead

        moveq   #11,%d7                 | 11: kernel
        move.l  %d7,PROG(%a6)
        movea.l %d1,%a2
        move.l  %d2,%d4                 | bytes to come
        moveq   #0,%d5                  | sum
        moveq   #9,%d1
1:      move.l  %d4,%d2
        addi.l  #511,%d2
        lsr.l   #8,%d2
        lsr.l   #1,%d2
        cmpi.l  #128,%d2
        bls.s   2f
        move.l  #128,%d2
2:      bsr     read
        add.l   %d2,%d1
        lsl.l   #7,%d2                  | longs
        move.l  %d4,%d0
        lsr.l   #2,%d0
        cmp.l   %d2,%d0
        bcc.s   2f
        move.l  %d0,%d2
2:      move.l  %d2,%d0
        lsl.l   #2,%d0
        sub.l   %d0,%d4
3:      add.l   (%a2)+,%d5
        subq.l  #1,%d2
        bne.s   3b
        tst.l   %d4
        bne.s   1b
        lea     badsum(%pc),%a0
        cmp.l   BUF+24(%a5),%d5
        bne     dead
        sub.l   BUF+12(%a5),%d3
        beq.s   2f
1:      clr.l   (%a2)+
        subq.l  #4,%d3
        bne.s   1b

2:      moveq   #12,%d7                 | 12: records behind the kernel, start
        move.l  %d7,PROG(%a6)
        lea     records(%pc),%a0
        move.w  #(recend-records)/2-1,%d0
        movea.l %a2,%a1
1:      move.w  (%a0)+,(%a1)+
        dbra    %d0,1b
        move.l  0x1C(%a6),memsize-records(%a2)
        move.l  0x18(%a6),clock-records(%a2)
        lea     starting(%pc),%a0
        bsr     puts
        clr.l   (%a4)
        moveq   #0,%d0
        movec   %d0,%vbr
        movec   %d0,%cacr
        movea.l BUF+20(%a5),%a1
        cinva   %bc
        jmp     (%a1)

        .balign 4                       | the padding below counts from here
records: .word  1,8                     | machine, FPU, MMU, CPU
        .long   14
        .word   3,8
        .long   4
        .word   4,8
        .long   4
        .word   2,8
        .long   4
        .word   5,12                    | memory
        .long   0
memsize: .long  0
        .word   0x8001,12               | interrupt controllers, timer, control
        .long   0xFF000000,1
        .word   0x8002,12
        .long   TIMER,0xA8
        .word   0x8005,12
        .long   CTL,8
        .word   0x86E8,36               | ours
        .long   1
clock:  .long   0
        .long   SERIAL,0x88,SD,0x48,0,0
        .word   7,16
        .asciz  "root=ld0a"
        .balign 4
        .word   0,0
recend:

| Command d0 with argument d1. Returns the error bits, 0 if all is well.
command: move.l %d1,4(%a4)
        move.l  %d0,8(%a4)
1:      move.l  12(%a4),%d0
        btst    #0,%d0
        bne.s   1b
        andi.l  #0x7C,%d0
        rts
| The same, or stop.
must:   move.l  %d0,-(%sp)
        bsr     command
        beq.s   1f
        move.l  %d0,-(%sp)
        lea     cmdtext(%pc),%a0
        bsr     puts
        move.l  4(%sp),%d0
        andi.l  #63,%d0
        bsr     hex
        bsr     space
        move.l  (%sp),%d0
        bsr     hex
        bsr     newline
        lea     badcard(%pc),%a0
        bra     dead
1:      addq.l  #4,%sp
        rts

| Read d2 sectors from d1 to a2, with three attempts. Keeps all registers.
read:   movem.l %d0-%d3/%a0,-(%sp)
        moveq   #2,%d3
1:      move.l  %a2,0x100(%a4)
        move.l  8(%sp),%d2
        move.l  %d2,%d0
        lsl.l   #8,%d0
        add.l   %d0,%d0
        move.l  %d0,0x104(%a4)
        ori.l   #0x02000000,%d2
        move.l  %d2,0x20(%a4)
        move.l  4(%sp),%d1
        tst.l   BYTES(%a5)
        beq.s   2f
        lsl.l   #8,%d1
        add.l   %d1,%d1
2:      move.l  #17+R1+READ,%d0
        cmpi.w  #1,%d2
        beq.s   2f
        addq.l  #1,%d0
2:      bsr     command
        move.l  %d0,-(%sp)
        bne.s   3f
        cmpi.w  #1,%d2
        beq.s   4f
3:      moveq   #0,%d1                  | stop the stream; after an error in any case
        move.l  #12+R1B,%d0
        bsr     command
4:      tst.l   (%sp)+
        beq.s   9f
        dbra    %d3,1b
        lea     badread(%pc),%a0
        bsr     puts
        move.l  4(%sp),%d0
        bsr     hex
        bsr     newline
        lea     stopped(%pc),%a0
        bra     dead
9:      movem.l (%sp)+,%d0-%d3/%a0
        rts

| Wait d0 ns, less than two seconds. Keeps d0.
delay:  move.l  %d1,-(%sp)
        move.l  %d2,-(%sp)
        move.l  TIMER,%d2
1:      move.l  TIMER,%d1
        sub.l   %d2,%d1
        cmp.l   %d0,%d1
        bcs.s   1b
        move.l  (%sp)+,%d2
        move.l  (%sp)+,%d1
        rts

tick:   clr.l   TIMER+0x1C
        addq.l  #1,TICKED(%a5)
        rte
trap:   lea     exception(%pc),%a0
        bsr.s   puts
        moveq   #0,%d0
        move.w  6(%sp),%d0
        bsr     hex
        bsr.s   space
        move.l  2(%sp),%d0
        bsr     hex
        bsr.s   newline
        lea     stopped(%pc),%a0
        bra     dead

space:  moveq   #' ',%d0
putc:   move.l  %d0,-(%sp)
1:      move.l  4(%a3),%d0
        btst    #1,%d0
        beq.s   1b
        move.l  (%sp)+,%d0
        move.l  %d0,(%a3)
        rts
newline: lea    crlf(%pc),%a0
puts:   moveq   #0,%d0
1:      move.b  (%a0)+,%d0
        beq.s   1f
        bsr.s   putc
        bra.s   1b
1:      rts
hex:    movem.l %d1-%d2,-(%sp)
        move.l  %d0,%d1
        moveq   #7,%d2
1:      rol.l   #4,%d1
        moveq   #15,%d0
        and.l   %d1,%d0
        cmpi.w  #10,%d0
        bcs.s   2f
        addq.w  #7,%d0
2:      addi.w  #'0',%d0
        bsr.s   putc
        dbra    %d2,1b
        movem.l (%sp)+,%d1-%d2
        rts

| Print a0 and stop; Ctrl-R restarts. Uses no RAM.
dead:   ori.l   #0x40,%d7
        move.l  %d7,PROG(%a6)
        moveq   #0,%d0
1:      move.b  (%a0)+,%d0
        beq.s   1f
2:      move.l  4(%a3),%d1
        btst    #1,%d1
        beq.s   2b
        move.l  %d0,(%a3)
        bra.s   1b
1:      move.l  (%a3),%d0
        cmpi.l  #18,%d0
        bne.s   1b
        moveq   #1,%d0
        move.l  %d0,4(%a6)
        bra.s   1b

hello:  .asciz  "\r\nnano68k 138K boot 1\r\n"
badram: .asciz  "memory error\r\n"
alltext: .asciz "testing all memory\r\n"
noint:  .asciz  "no timer interrupt\r\n"
nocard: .asciz  "no card\r\n"
badcard: .asciz "card does not start\r\n"
noimage: .asciz "no boot image\r\n"
badhead: .asciz "bad image header\r\n"
badsum: .asciz  "bad image checksum\r\n"
badread: .asciz "card read error, block at sector "
cmdtext: .asciz "command and status "
exception: .asciz "exception "
stopped: .asciz "stopped\r\n"
starting: .asciz "starting\r\n"
crlf:   .asciz  "\r\n"
        .balign 4
end:
