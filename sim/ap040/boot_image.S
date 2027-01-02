| Image for the test of the 138K's boot ROM: checks the state it is started in and the boot record, then prints "image ok".
| Key 1 held: then restarts the machine with wrong reset vectors in the data cache. Linked at 10000. Contract: docs/system/m138k-devices.md, Boot ROM
        .text
        .globl  start
start:  move.w  %sr,%d7
        lea     0xF000,%sp              | below the image
        lea     s_sr,%a0
        andi.w  #0xFF00,%d7             | the condition codes may be anything
        cmpi.w  #0x2700,%d7
        bne     fail
        lea     s_vbr,%a0
        movec   %vbr,%d0
        tst.l   %d0
        bne     fail
        lea     s_cacr,%a0
        movec   %cacr,%d0
        tst.l   %d0
        bne     fail
        lea     s_mmu,%a0
        movec   %tc,%d0
        tst.w   %d0
        bne     fail
        .irp    r,itt0,itt1,dtt0,dtt1
        movec   %\r,%d0
        btst    #15,%d0
        bne     fail
        .endr
        lea     s_irq,%a0
        moveq   #0,%d0                  | no interrupt enabled: nothing may be pending at any controller
        lea     0xFF000004,%a1
        moveq   #5,%d1
1:      or.l    (%a1),%d0
        lea     0x1000(%a1),%a1
        dbra    %d1,1b
        or.l    0xFF006010,%d0
        or.l    0xFF020008,%d0
        tst.l   %d0
        bne     fail
        lea     content,%a0             | every sector arrived in order
        lea     tail,%a1
        move.l  #20000,%d1
        moveq   #0,%d0
1:      cmp.l   (%a1)+,%d0
        bne     fail
        addq.l  #1,%d0
        cmp.l   %d0,%d1
        bne.s   1b
        lea     clear,%a0
        lea     bss,%a1
        move.w  #511,%d1
1:      tst.l   (%a1)+                  | memory held random values before
        bne     fail
        dbra    %d1,1b
        lea     record,%a0
        lea     want,%a2                | the record follows the image's memory
1:      move.l  (%a2)+,%d0
        cmpi.l  #0x1C1C1C1C,%d0         | taken from the control registers
        bne.s   2f
        move.l  0xFF00901C,%d0
2:      cmpi.l  #0x18181818,%d0
        bne.s   2f
        move.l  0xFF009018,%d0
2:      cmp.l   (%a1)+,%d0
        bne.s   fail
        cmpa.l  #wantend,%a2
        bne.s   1b
        lea     ok,%a0
fail:   bsr.s   puts
        cmpa.l  #okend,%a0
        bne.s   1f
        move.l  0xFF009028,%d0
        btst    #1,%d0
        beq.s   1f
        cinva   %bc                     | leave wrong reset vectors in the data cache: a restart must not see them
        move.l  #0xC020,%d0             | the first 16 MiB copyback
        movec   %d0,%dtt0
        move.l  #0x80000000,%d0
        movec   %d0,%cacr
        move.l  #0xD99,4
        moveq   #1,%d0
        move.l  %d0,0xFF009004
1:      bra.s   1b
puts:   moveq   #0,%d0
1:      move.b  (%a0)+,%d0
        beq.s   2f
3:      move.l  0xFF020004,%d1
        btst    #1,%d1
        beq.s   3b
        move.l  %d0,0xFF020000
        bra.s   1b
2:      rts
s_sr: .asciz "image: wrong status register\r\n"
s_vbr: .asciz "image: wrong VBR\r\n"
s_cacr: .asciz "image: wrong CACR\r\n"
s_mmu: .asciz "image: wrong MMU state\r\n"
s_irq: .asciz "image: wrong interrupt enable\r\n"
content: .asciz "image: wrong content\r\n"
clear:  .asciz  "image: memory not cleared\r\n"
record: .asciz  "image: wrong record\r\n"
ok:     .asciz  "image ok\r\n"
okend:  .balign 4
want:   .word   1,8,0,14, 3,8,0,4, 4,8,0,4, 2,8,0,4, 5,12,0,0
        .long   0x1C1C1C1C
        .word   0x8001,12
        .long   0xFF000000,1
        .word   0x8002,12
        .long   0xFF006000,0xA8
        .word   0x8005,12
        .long   0xFF009000,8
        .word   0x86E8,36
        .long   1,0x18181818,0xFF020000,0x88,0xFF021000,0x48,0,0
        .word   7,16
        .ascii  "root=ld0a\0\0\0"
        .long   0
wantend:
tail:   .set    n,0
        .rept   20000
        .long   n
        .set    n,n+1
        .endr
bss:                                    | 2048 bytes, not in the file
