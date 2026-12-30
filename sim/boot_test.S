| Image for the boot ROM test: checks the state it is started in, then writes and reads a
| card block with interrupts. Linked at 20000. Contract: docs/system/nano.md, Boot.
        .equ SYS,0x40000000
        .equ SERIAL,0x40020000
        .text
        .globl  start
start:  movea.l %a0,%a2
        lea     0x1F000,%sp             | below the image
        cmpi.l  #0x4e36384b,%d0
        bne     fail
        cmpa.l  #0x1000,%a2
        bne     fail
        move.w  %sr,%d0
        andi.w  #0xff00,%d0
        cmpi.w  #0x2700,%d0
        bne     fail
        cmpi.l  #0x4e36384b,(%a2)+
        bne     fail
        cmpi.l  #1,(%a2)+
        bne     fail
        cmpi.l  #0x800000,(%a2)+
        bne     fail
        move.l  (%a2)+,%d0
        cmp.l   0x40010004,%d0
        bne     fail
        tst.l   (%a2)+
        bne     fail
        tst.l   (%a2)+
        bne     fail
        subq.l  #8,%sp
        pmove   %tc,(%sp)
        tst.l   (%sp)
        bne     fail
        pmove   %tt0,(%sp)
        tst.l   (%sp)
        bne     fail
        lea     tail,%a0                | all sectors arrived in order
        move.w  #299,%d1
        moveq   #0,%d0
1:      cmp.l   (%a0)+,%d0
        bne     fail
        addq.l  #1,%d0
        dbra    %d1,1b
        lea     bss,%a0
        move.w  #255,%d1
1:      tst.l   (%a0)+                  | memory held random values before
        bne     fail
        dbra    %d1,1b

        move.l  #sdint,0x68
        lea     SD,%a3
        move.w  #2,CTRL                 | interrupt enabled
        lea     SDBUF(%a3),%a0
        moveq   #0,%d1
1:      move.w  %d1,(%a0)+
        addi.w  #0x1235,%d1
        cmpa.l  #SD+0x400,%a0
        bne.s   1b
        moveq   #20,%d1                 | block 20; bytes on an old card
        tst.w   0x3024
        beq.s   1f
        lsl.l   #8,%d1
        add.l   %d1,%d1
1:      move.w  #0x58,%d0
        bsr     sdcmd
        bne     fail
        move.w  #0xfe,6(%a3)
        moveq   #3,%d2
        bsr     block
        moveq   #0x51,%d0
        bsr     sdcmd
        bne     fail
        lea     SDBUF(%a3),%a0          | the buffer must come from the card
        moveq   #127,%d0
1:      clr.l   (%a0)+
        dbra    %d0,1b
        moveq   #2,%d2
        bsr     block
        lea     SDBUF(%a3),%a0
        moveq   #0,%d1
1:      cmp.w   (%a0)+,%d1
        bne     fail
        addi.w  #0x1235,%d1
        cmpa.l  #SD+0x400,%a0
        bne.s   1b
        reset
        tst.w   (%a3)                   | RESET reaches the card interface
        bne     fail
        lea     good(%pc),%a0
        bra.s   puts
fail:   lea     bad(%pc),%a0
puts:   move.b  (%a0)+,%d0
        beq.s   .
1:      btst    #1,SERIAL+3
        beq.s   1b
        andi.w  #0xff,%d0
        move.w  %d0,SERIAL
        bra.s   puts

block:  clr.w   %d3                     | d2 = command
        move.w  %d2,2(%a3)
        stop    #0x2100
        move.w  #0x2700,%sr
        cmpi.w  #1,%d3
        bne     fail
        bra     sdoff
sdint:  move.w  4(%a3),%d0
        andi.w  #0xd,%d0                | done only
        bne     fail
        cmpi.w  #4,SYS+4                | pending: level 2
        bne     fail
        move.w  #2,4(%a3)
        addq.w  #1,%d3
        rte
good:   .asciz  "image ok\r\n"
bad:    .asciz  "image FAILED\r\n"
        .balign 4
        .include "rtl/system/sd.S"
        .balign 4
tail:   .set    i,0
        .rept   300
        .long   i
        .set    i,i+1
        .endr
        .bss
bss:    .space  1024
