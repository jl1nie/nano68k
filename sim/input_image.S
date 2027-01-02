| Boot image for the Nano's keyboard and mouse test in sim/tb_system.sv: enables the queue's interrupt, says "input ready",
| takes the keyboard and the mouse record that the bench's INPUT frames make, each at level 4, and says "input done".
| Linked at 20000. Contract: docs/host/README.md, "The circuit" and acceptance 2
        .equ    SYS,0x40000000
        .equ    SERIAL,0x40020000
        .equ    INPUT,0x40050000
        .equ    STATUS,4
        .equ    INTEN,8
        .equ    HEAD,12
        .equ    DATA,16
        .equ    POP,20
        .text
        .globl  start
start:  move.w  #0x2700,%sr
        lea     0x1F000,%sp             | below the image
        lea     INPUT,%a5
        lea     s_reset,%a1
        cmpi.l  #0x4E324849,(%a5)       | two words, high half first
        bne     fail
        cmpi.w  #0x4849,2(%a5)
        bne     fail
        tst.l   STATUS(%a5)
        bne     fail
        tst.l   INTEN(%a5)
        bne     fail
        tst.l   HEAD(%a5)
        bne     fail
        tst.l   24(%a5)                 | unused offsets read 0
        bne     fail
        tst.w   0x104(%a5)
        bne     fail
        | a byte write is a bus error and changes nothing
        lea     s_byte,%a1
        move.l  #berr,0x8
        move.l  %sp,saved
        moveq   #1,%d0
        move.b  %d0,INTEN+3(%a5)
        bra     fail
berr:   movea.l saved,%sp
        lea     s_byte,%a1
        tst.l   INTEN(%a5)
        bne     fail
        move.l  #trap,0x8
        move.l  #record,0x70            | level 4 autovector
        moveq   #1,%d0
        move.l  %d0,INTEN(%a5)
        lea     s_inten,%a1
        cmpi.l  #1,INTEN(%a5)
        bne     fail
        lea     seen,%a2
        move.w  #0x2000,%sr
        lea     ready,%a0
        bsr     puts
1:      cmpi.l  #2,count
        blt.s   1b
        move.w  #20000,%d0              | an interrupt that stayed would be taken again and again
1:      dbra    %d0,1b
        lea     s_count,%a1
        cmpi.l  #2,count
        bne     fail
        cmpi.l  #4,STATUS(%a5)          | empty, nothing lost, attached
        bne     fail
        tst.w   SYS+4
        bne     fail
        lea     s_record,%a1
        lea     seen,%a2
        cmpi.l  #0x04050201,(%a2)       | left Shift, keys 04 to 09
        bne     fail
        cmpi.l  #0x06070809,4(%a2)
        bne     fail
        cmpi.l  #0xFF000102,8(%a2)      | button 1, wheel -1
        bne     fail
        cmpi.l  #0xFFFD0005,12(%a2)     | moved -3, 5
        bne     fail
        move.w  #0x2700,%sr
        lea     done,%a0
        bsr     puts
1:      bra.s   1b

| one record: HEAD and DATA read twice, as after a page fault, then POP
record: movem.l %d0-%d1,-(%sp)
        lea     s_level,%a1
        cmpi.w  #0x10,SYS+4             | pending: level 4
        bne     fail
        move.l  HEAD(%a5),%d0
        move.l  DATA(%a5),%d1
        lea     s_again,%a1
        cmp.l   HEAD(%a5),%d0
        bne     fail
        cmp.l   DATA(%a5),%d1
        bne     fail
        move.l  %d0,(%a2)+
        move.l  %d1,(%a2)+
        move.w  #1,POP+2(%a5)           | the word at 16 hex
        addq.l  #1,count
        movem.l (%sp)+,%d0-%d1
        rte
trap:   lea     s_trap,%a1
fail:   movea.l %a1,%a0
        bsr.s   puts
1:      bra.s   1b
puts:   movem.l %d0,-(%sp)
1:      move.b  (%a0)+,%d0
        beq.s   2f
3:      btst    #1,SERIAL+3
        beq.s   3b
        andi.w  #0xff,%d0
        move.w  %d0,SERIAL
        bra.s   1b
2:      movem.l (%sp)+,%d0
        rts
        .balign 4
count:  .long   0
saved:  .long   0
seen:   .space  64
ready:  .asciz  "input ready\r\n"
done:   .asciz  "input done\r\n"
s_reset: .asciz "input: wrong reset state\r\n"
s_byte: .asciz  "input: byte write\r\n"
s_inten: .asciz "input: INTEN\r\n"
s_level: .asciz "input: wrong pending level\r\n"
s_count: .asciz "input: wrong number of interrupts\r\n"
s_record: .asciz "input: wrong record\r\n"
s_again: .asciz "input: a read changed something\r\n"
s_trap: .asciz  "input: exception\r\n"
        .balign 4
