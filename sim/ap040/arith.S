| Integer multiply and divide, signed and unsigned, and the FPU's arithmetic on pseudo-random operands, for
| check-netlist040.sh: every result is written to memory, where the netlist's bus is compared with the RTL's.
| Caches and MMU stay off. Any exception loops, so the run does not end.
        .equ DEVDONE,0xF0080C
        .equ OUT,0x100000
        .text
        .globl start
vec:    .long 0x7E00,start
        .rept 254
        .long bad
        .endr
bad:    bra     bad
start:  move.w  #0x2700,%sr
        lea     OUT,%a0
        move.l  #0x2545F491,%d7         | xorshift state
        move.w  #199,%d6
next:   bsr     rand
        move.l  %d0,%d1                 | operands: d1, d2 (d2 odd: never zero)
        bsr     rand
        move.l  %d0,%d2
        or.l    #1,%d2
        bsr     rand
        move.l  %d0,%d4
        btst    #0,%d6
        beq     1f
        asr.l   #8,%d2                  | small divisors every second round
        asr.l   #8,%d2
        or.l    #1,%d2
1:      move.l  %d1,%d3
        muls.w  %d2,%d3
        bsr     put
        move.l  %d1,%d3
        mulu.w  %d2,%d3
        bsr     put
        move.l  %d1,%d3
        muls.l  %d2,%d3
        bsr     put
        move.l  %d1,%d3
        mulu.l  %d2,%d5:%d3
        bsr     put
        move.l  %d5,(%a0)+
        move.l  %d1,%d3
        muls.l  %d2,%d5:%d3
        bsr     put
        move.l  %d5,(%a0)+
        move.l  %d1,%d3
        divs.w  %d2,%d3
        bsr     put
        move.l  %d1,%d3
        divu.w  %d2,%d3
        bsr     put
        move.l  %d1,%d3
        divsl.l %d2,%d5:%d3
        bsr     put
        move.l  %d5,(%a0)+
        move.l  %d1,%d3
        divul.l %d2,%d5:%d3
        bsr     put
        move.l  %d5,(%a0)+
        move.l  %d4,%d5                 | 64 by 32 bits, signed and unsigned
        asr.l   #3,%d5
        move.l  %d1,%d3
        divs.l  %d2,%d5:%d3
        bsr     put
        move.l  %d5,(%a0)+
        move.l  %d4,%d5
        lsr.l   #3,%d5
        move.l  %d1,%d3
        divu.l  %d2,%d5:%d3
        bsr     put
        move.l  %d5,(%a0)+
| FPU: normal single-precision operands with exponents near each other, and an integer one
        move.l  %d1,%d3
        and.l   #0x87FFFFFF,%d3
        or.l    #0x38000000,%d3
        fmove.s %d3,%fp0
        move.l  %d2,%d3
        and.l   #0x87FFFFFF,%d3
        or.l    #0x38000000,%d3
        fmove.s %d3,%fp1
        fmove.l %d4,%fp2
        fmove.x %fp0,%fp3
        fadd.x  %fp1,%fp3
        bsr     fput
        fmove.x %fp0,%fp3
        fsub.x  %fp1,%fp3
        bsr     fput
        fmove.x %fp0,%fp3
        fmul.x  %fp1,%fp3
        bsr     fput
        fmove.x %fp0,%fp3
        fdiv.x  %fp1,%fp3
        bsr     fput
        fmove.x %fp0,%fp3
        fabs.x  %fp3
        fsqrt.x %fp3
        bsr     fput
        fmove.x %fp2,%fp3
        fdadd.x %fp0,%fp3
        fneg.x  %fp3
        bsr     fput
        fmove.x %fp2,%fp3
        fsdiv.x %fp1,%fp3
        fmove.l %fp3,(%a0)+
        fmove.s %fp3,(%a0)+
        fcmp.x  %fp0,%fp1
        fmove.l %fpsr,%d3
        move.l  %d3,(%a0)+
        dbra    %d6,next
        move.l  #1,DEVDONE
        bra     .
put:    move.w  %ccr,(%a0)+
        move.l  %d3,(%a0)+
        rts
fput:   fmove.x %fp3,(%a0)+
        fmove.d %fp3,(%a0)+
        fmove.l %fpsr,%d3
        move.l  %d3,(%a0)+
        rts
rand:   move.l  %d7,%d0
        moveq   #13,%d3
        lsl.l   %d3,%d0
        eor.l   %d0,%d7
        move.l  %d7,%d0
        moveq   #17,%d3
        lsr.l   %d3,%d0
        eor.l   %d0,%d7
        move.l  %d7,%d0
        lsl.l   #5,%d0
        eor.l   %d0,%d7
        move.l  %d7,%d0
        rts
