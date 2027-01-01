| Image for the system test of the 138K's keyboard and mouse circuit: enables its interrupt, says "input ready", takes a
| keyboard record and a mouse record that sim/ap040/tb_m138k.sv +input sends as INPUT frames on the serial line, and a
| keyboard record from the report ports of socket 1, each in the level 2 interrupt, and says "input done". Linked at
| 10000. Contract: docs/system/input138.md, docs/host/README.md acceptance 2
        .equ    INPUT,0xFF023000
        .equ    STATUS,4
        .equ    INTEN,8
        .equ    HEAD,12
        .equ    DATA,16
        .equ    POP,20
        .equ    PIC2,0xFF001010         | enable bits of the controller of level 2
        .equ    SERIAL,0xFF020000
        .text
        .globl  start
start:  move.w  #0x2700,%sr
        lea     0xF000,%sp
        lea     SERIAL,%a3
        lea     INPUT,%a5
        lea     0x1000,%a0              | vector table
        movea.l %a0,%a1
        moveq   #63,%d0
1:      move.l  #trap,(%a1)+
        dbra    %d0,1b
        move.l  #record,0x68(%a0)       | level 2 autovector
        movec   %a0,%vbr

        lea     s_reset,%a1
        cmpi.l  #0x4E384849,(%a5)
        bne     fail
        tst.l   STATUS(%a5)
        bne     fail
        tst.l   INTEN(%a5)
        bne     fail
        moveq   #1,%d0
        move.l  %d0,PIC2
        move.l  %d0,INTEN(%a5)
        lea     seen,%a2
        move.w  #0x2000,%sr
        lea     ready,%a0
        bsr     puts
1:      cmpi.l  #3,count
        blt.s   1b
        move.w  #20000,%d0              | an interrupt that stayed would be taken again and again
1:      dbra    %d0,1b
        lea     s_count,%a1
        cmpi.l  #3,count
        bne     fail
        cmpi.l  #4,STATUS(%a5)          | empty, nothing lost, attached
        bne     fail
        lea     s_record,%a1
        lea     seen,%a2
        cmpi.l  #0x04050201,(%a2)       | socket 0, the PC: left Shift, keys 04 to 09
        bne     fail
        cmpi.l  #0x06070809,4(%a2)
        bne     fail
        cmpi.l  #0xFF000102,8(%a2)      | socket 0: button 1, wheel -1
        bne     fail
        cmpi.l  #0xFFFD0005,12(%a2)     | moved -3, 5
        bne     fail
        cmpi.l  #0x1B1C2011,16(%a2)     | socket 1: right Shift, keys 1B to 1D
        bne     fail
        cmpi.l  #0x1D000000,20(%a2)
        bne     fail
        move.w  #0x2700,%sr
        lea     done,%a0
        bsr     puts
1:      bra.s   1b

| one record: HEAD and DATA read twice, as after a page fault, then POP
record: movem.l %d0-%d1,-(%sp)
        move.l  HEAD(%a5),%d0
        move.l  DATA(%a5),%d1
        lea     s_again,%a1
        cmp.l   HEAD(%a5),%d0
        bne     fail
        cmp.l   DATA(%a5),%d1
        bne     fail
        move.l  %d0,(%a2)+
        move.l  %d1,(%a2)+
        moveq   #1,%d0
        move.l  %d0,POP(%a5)
        addq.l  #1,count
        movem.l (%sp)+,%d0-%d1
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
count:  .long   0
seen:   .space  64
ready:  .asciz  "input ready\r\n"
done:   .asciz  "input done\r\n"
s_reset: .asciz "input: wrong reset state\r\n"
s_count: .asciz "input: wrong number of interrupts\r\n"
s_record: .asciz "input: wrong record\r\n"
s_again: .asciz "input: a read changed something\r\n"
s_trap: .asciz  "input: exception\r\n"
