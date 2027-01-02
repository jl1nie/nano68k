| Image for the system test of the 138K's display: draws through the window at FF800000, changes START, depth and palette,
| waits for frame interrupts, uses the RESET instruction and a restart by command, then has the BitBLT circuit draw. It
| announces each picture with "pN";
| sim/ap040/tb_m138k.sv +picture compares it pixel by pixel. Linked at 10000. Contract: docs/video/display138.md
        .equ    WIN,0xFF800000
        .equ    DISP,0xFF022000
        .equ    CONTROL,4
        .equ    START,8
        .equ    PALETTE,12
        .equ    STATUS,16
        .equ    INTEN,20
        .equ    FRAMES,24
        .equ    SIZE,28
        .equ    DST,0x40
        .equ    DBASE,0x44
        .equ    SRC,0x48
        .equ    SBASE,0x4C
        .equ    PITCH,0x50
        .equ    BSIZE,0x54
        .equ    COLOR,0x58
        .equ    BLIT,0x5C
        .equ    GLYPH,0x40000           | a picture of one bit a pixel, off the screen
        .equ    PIC4,0xFF003010         | enable bits of the controller of level 4
        .equ    SERIAL,0xFF020000
        .equ    RAMSIZE,0xFF00901C
        .equ    COMMAND,0xFF009004
        .equ    K,0x9E3779B1            | long word i of the framebuffer holds i times this
        .equ    MARK,WIN+0x60010        | in the framebuffer, so it is in memory at the restart
        .equ    FILL,0x10000            | long words drawn
        .text
        .globl  start
start:  move.w  #0x2700,%sr
        lea     0xF000,%sp
        lea     SERIAL,%a3
        lea     DISP,%a5
        lea     0x1000,%a0              | vector table
        movea.l %a0,%a1
        moveq   #63,%d0
1:      move.l  #trap,(%a1)+
        dbra    %d0,1b
        move.l  #frame,0x70(%a0)        | level 4 autovector
        movec   %a0,%vbr

        lea     s_reset,%a1             | after power on and after a restart the display is in its reset state
        cmpi.l  #0x4E385644,(%a5)
        bne     fail
        tst.l   CONTROL(%a5)
        bne     fail
        cmpi.l  #0x24,STATUS(%a5)       | the BitBLT circuit is there, and the picture can be turned
        bne     fail
        tst.l   INTEN(%a5)
        bne     fail
        tst.l   FRAMES(%a5)
        bne     fail
        cmpi.l  #0x80000,SIZE(%a5)
        bne     fail
        cmpi.l  #0x1A57C0DE,MARK
        beq     again

| ---- draw: long words, then parts again as bytes, words and bursts, then read through the RAM address
        lea     WIN,%a0
        move.l  #FILL,%d1
        moveq   #0,%d0
1:      move.l  %d0,(%a0)+
        add.l   #K,%d0
        subq.l  #1,%d1
        bne.s   1b
        lea     WIN+0x2A00,%a0          | 4096 bytes, one at a time
        move.l  #0x2A00/4*K,%d0
        move.w  #1023,%d1
1:      rol.l   #8,%d0
        move.b  %d0,(%a0)+
        rol.l   #8,%d0
        move.b  %d0,(%a0)+
        rol.l   #8,%d0
        move.b  %d0,(%a0)+
        rol.l   #8,%d0
        move.b  %d0,(%a0)+
        add.l   #K,%d0
        dbra    %d1,1b
        lea     WIN+0x5000,%a0          | 4096 bytes in words
        move.l  #0x5000/4*K,%d0
        move.w  #1023,%d1
1:      swap    %d0
        move.w  %d0,(%a0)+
        swap    %d0
        move.w  %d0,(%a0)+
        add.l   #K,%d0
        dbra    %d1,1b
        lea     0x20000,%a0             | and lines of 16 bytes, from RAM
        move.l  #0x8000/4*K,%d0
        move.w  #1023,%d1
1:      move.l  %d0,(%a0)+
        add.l   #K,%d0
        dbra    %d1,1b
        lea     0x20000,%a0
        lea     WIN+0x8000,%a1
        move.w  #255,%d1
1:      move16  (%a0)+,(%a1)+
        dbra    %d1,1b
        lea     s_ram,%a1
        movea.l RAMSIZE,%a0
        suba.l  #0x80000,%a0            | the framebuffer's RAM address
        move.l  #0x2A00,%d1
        cmpi.l  #0x2A00/4*K,(%a0,%d1.l)
        bne     fail
        move.l  #0x5FFC,%d1
        cmpi.l  #0x5FFC/4*K,(%a0,%d1.l)
        bne     fail
        move.l  #0x8FFC,%d1
        cmpi.l  #0x8FFC/4*K,(%a0,%d1.l)
        bne     fail

| ---- three pictures
        move.l  #0xF0A05010,PALETTE(%a5)
        move.l  #0x1280,START(%a5)
        bsr     show_two
        lea     p1,%a0
        bsr     picture
        move.l  #0x2A00,START(%a5)
        bsr     wait
        lea     p2,%a0
        bsr     picture
        move.l  #0xC8905818,PALETTE(%a5)
        move.l  #0x0380,START(%a5)
        move.l  #1,CONTROL(%a5)         | one bit a pixel
        bsr     wait
        lea     p3,%a0
        bsr     picture

| ---- the RESET instruction, then a restart by command with the display running
        reset
        lea     s_instr,%a1
        tst.l   CONTROL(%a5)
        bne     fail
        tst.l   INTEN(%a5)
        bne     fail
        tst.l   START(%a5)
        bne     fail
        move.l  #0x1280,START(%a5)
        move.l  #0xF0A05010,PALETTE(%a5)
        bsr     show_two
        move.l  #0x1A57C0DE,MARK
        move.w  #20000,%d1              | some way into a frame, lines being fetched
1:      dbra    %d1,1b
        lea     s_late,%a1
        move.l  STATUS(%a5),%d0         | registers take long words only
        btst    #1,%d0
        bne     fail
        moveq   #1,%d0
        move.l  %d0,COMMAND
1:      bra.s   1b

again:  clr.l   MARK
        move.l  #0x1280,START(%a5)
        move.l  #0xF0A05010,PALETTE(%a5)
        bsr     show_two
        lea     p4,%a0
        bsr     picture

| ---- BitBLT: what sim/ap040/tb_m138k.sv does to its copy of the framebuffer before it compares picture 5
        lea     s_blit,%a1
        move.l  #0x01400140,PITCH(%a5)  | 320 bytes a line, as the screen
        clr.l   DBASE(%a5)
        clr.l   SBASE(%a5)
        clr.l   SRC(%a5)
        moveq   #2,%d0                  | fill
        move.l  %d0,COLOR(%a5)
        move.l  #0x000A0015,DST(%a5)
        move.l  #0x0028012C,BSIZE(%a5)
        clr.l   BLIT(%a5)
        bsr     blit_wait
        move.l  #0x11,INTEN(%a5)        | a copy overlapping itself, down and right, with its interrupt
        clr.l   blits
        move.l  #0x00640003,SRC(%a5)
        move.l  #0x00670004,DST(%a5)
        move.l  #0x003C0258,BSIZE(%a5)
        moveq   #1,%d0
        move.l  %d0,BLIT(%a5)
1:      tst.l   blits
        beq.s   1b
        moveq   #1,%d0
        move.l  %d0,INTEN(%a5)
        move.l  #0x019D0000,SRC(%a5)    | a scroll: up by 13 lines
        move.l  #0x01900000,DST(%a5)
        move.l  #0x00640500,BSIZE(%a5)
        moveq   #1,%d0
        move.l  %d0,BLIT(%a5)
        bsr     blit_wait
        move.l  #GLYPH/32*32,SBASE(%a5) | a glyph written just before the command: it is still on its way through L2
        move.l  #0x01400020,PITCH(%a5)
        clr.l   SRC(%a5)
        move.l  #0x012C0065,DST(%a5)
        move.l  #0x000D000D,BSIZE(%a5)
        moveq   #1,%d0
        move.l  %d0,COLOR(%a5)
        lea     WIN+GLYPH,%a0
        moveq   #0,%d0
        moveq   #12,%d1
1:      move.l  %d0,(%a0)
        adda.w  #32,%a0
        add.l   #K,%d0
        dbra    %d1,1b
        moveq   #0x12,%d0               | expand, background left alone
        move.l  %d0,BLIT(%a5)
        bsr     blit_wait
        moveq   #3,%d0                  | and with a background
        move.l  %d0,COLOR(%a5)
        move.l  #0x012C00C9,DST(%a5)
        moveq   #2,%d0
        move.l  %d0,BLIT(%a5)
        bsr     blit_wait
        move.l  #0x025800FA,DST(%a5)    | XOR
        move.l  #0x0009004D,BSIZE(%a5)
        moveq   #4,%d0
        move.l  %d0,BLIT(%a5)
        bsr     blit_wait
        clr.l   START(%a5)
        bsr     wait
        lea     p5,%a0
        bsr     picture
        clr.l   INTEN(%a5)
        move.w  #0x2700,%sr
        lea     done,%a0
        bsr     puts
1:      bra.s   1b

| until the BitBLT circuit reports done
blit_wait:
        move.l  STATUS(%a5),%d0
        btst    #4,%d0
        beq.s   blit_wait
        moveq   #16,%d0
        move.l  %d0,STATUS(%a5)
        rts
| on, two bits, with the frame interrupt
show_two:
        moveq   #1,%d0
        move.l  %d0,PIC4
        move.l  %d0,INTEN(%a5)
        moveq   #3,%d0
        move.l  %d0,CONTROL(%a5)
        move.w  #0x2000,%sr
| until a frame has started that uses what was written before
wait:   moveq   #1,%d0
        move.l  %d0,STATUS(%a5)
        move.l  ticks,%d0
1:      cmp.l   ticks,%d0
        beq.s   1b
        rts
| announce, and leave the picture alone while the bench looks: two more frames
picture:
        bsr.s   puts
        move.l  FRAMES(%a5),%d2
        bsr.s   wait
        bsr.s   wait
        lea     s_count,%a1
        sub.l   FRAMES(%a5),%d2
        neg.l   %d2
        cmpi.l  #2,%d2
        blt.s   fail
        lea     s_late,%a1
        move.l  STATUS(%a5),%d0
        btst    #1,%d0
        bne.s   fail
        rts
frame:  move.l  %d0,-(%sp)
        move.l  STATUS(%a5),%d0
        btst    #0,%d0
        beq.s   1f
        addq.l  #1,ticks
        move.l  #1,STATUS(%a5)
1:      btst    #4,%d0
        beq.s   2f
        move.l  INTEN(%a5),%d0          | only when its interrupt is on: blit_wait polls
        btst    #4,%d0
        beq.s   2f
        moveq   #16,%d0
        move.l  %d0,STATUS(%a5)
        addq.l  #1,blits
2:      move.l  (%sp)+,%d0
        rte
trap:   lea     s_trap,%a1
fail:   movea.l %a1,%a0
        bsr.s   puts
1:      bra.s   1b
puts:   movem.l %d0-%d1,-(%sp)
        moveq   #0,%d0
1:      move.b  (%a0)+,%d0
        beq.s   2f
3:      move.l  4(%a3),%d1
        btst    #1,%d1
        beq.s   3b
        move.l  %d0,(%a3)
        bra.s   1b
2:      movem.l (%sp)+,%d0-%d1
        rts
ticks:  .long   0
blits:  .long   0
p1:     .asciz  "p1\n"
p2:     .asciz  "p2\n"
p3:     .asciz  "p3\n"
p4:     .asciz  "p4\n"
p5:     .asciz  "p5\n"
s_blit: .asciz  "display: BitBLT\r\n"
done:   .asciz  "picture done\r\n"
s_reset: .asciz "display: wrong reset state\r\n"
s_ram:  .asciz  "display: RAM address differs\r\n"
s_instr: .asciz "display: RESET instruction\r\n"
s_count: .asciz "display: frames not counted\r\n"
s_late: .asciz  "display: underrun\r\n"
s_trap: .asciz  "display: exception\r\n"
