| SD card bytes and commands, for the boot ROM and test programs. a3 = SD registers.
| CTRL holds the control word without card select.
        .equ SD,0x40030000
        .equ SDBUF,0x200                | from a3
        .equ CTRL,0x3020
| Send command d0.b with argument d1. Returns the response in d0, 0 with Z set if good.
| The card stays selected.
sdcmd:  movem.l %d1-%d4,-(%sp)
        move.w  %d0,%d4
        move.w  CTRL,%d0
        addq.w  #1,%d0
        move.w  %d0,(%a3)
        moveq   #-1,%d0
        bsr.s   sdbyte
        moveq   #0,%d2                  | CRC7 in bits 7:1
        move.w  %d4,%d0
        bsr.s   sdsend
        .rept   4
        rol.l   #8,%d1
        move.w  %d1,%d0
        bsr.s   sdsend
        .endr
        move.w  %d2,%d0
        ori.w   #1,%d0
        bsr.s   sdbyte
        moveq   #9,%d3
1:      moveq   #-1,%d0
        bsr.s   sdbyte
        tst.b   %d0
        bpl.s   2f
        dbra    %d3,1b
2:      movem.l (%sp)+,%d1-%d4
        tst.w   %d0
        rts
sdsend: eor.b   %d0,%d2
        moveq   #7,%d3
1:      add.b   %d2,%d2
        bcc.s   2f
        eori.b  #0x12,%d2
2:      dbra    %d3,1b
| Exchange the byte in d0.
sdbyte: move.w  %d0,6(%a3)
        move.w  #1,2(%a3)
1:      btst    #0,5(%a3)
        bne.s   1b
        move.w  6(%a3),%d0
        rts
| Deselect the card and give it eight clocks.
sdoff:  move.w  CTRL,(%a3)
        moveq   #-1,%d0
        bra.s   sdbyte
