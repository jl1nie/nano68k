| Start values: a0 AB-2, a1 CD-2, a2 AB-18, a3 CD+20, a4 device, a5 AB, a6 CD, a7 stack boundary+4;
| the longs at AB+40 and CD-2 are pointers to CD-3 and AB-1. Undefined flags are overwritten.
 snip | 0
        move.l  (%a0),(%a1)
        done
 snip
        move.l  (%a0)+,-(%a3)
        move.w  (%a5)+,(%a6)+
        move.b  -(%a0),(%a1)+
        done
 snip
        move.w  (-1,%a5),(-1,%a6)
        move.l  (-3,%a5),(-1,%a6)
        done
 snip
        move.l  %d1,(%a0)
        add.l   (%a0),%d1
        move.l  %d1,(%a1)
        sub.l   (%a1),%d2
        done
 snip | 4
        movem.l %d0-%d7/%a0-%a3,-(%sp)
        addq.l  #1,(%sp)
        movem.l (%sp)+,%d0-%d3
        done
 snip
        movem.l (-20,%a5),%d0-%d7
        movem.l %d0-%d7,(-14,%a6)
        done
 snip
        movem.w (%a0)+,%d0-%d5
        movem.w %d0-%d5,-(%a6)
        done
 snip
        movem.l (-8,%a5,%d0.l),%d0/%d3/%a5
        done
 snip | 8
        movem.l (%a0)+,%d1/%d2/%a0
        done
 snip
        add.l   %d1,(%a0)
        addq.w  #1,(-1,%a5)
        neg.l   (%a1)
        done
 snip
        negx.l  (%a0)
        roxl.w  (-1,%a6)
        addx.l  %d1,%d2
        negx.b  (%a5)
        done
 snip
        addq.l  #2,%a5
        addq.l  #1,%a6
        addx.l  -(%a5),-(%a6)
        subx.w  -(%a5),-(%a6)
        done
 snip | 12
        abcd    -(%a5),-(%a6)
        pack    -(%a5),-(%a6),#0x123
        unpk    -(%a5),-(%a6),#0x3030
        tst.l   %d1
        done
 snip
        tas     (%a5)
        tas     (-1,%a6)
        smi     (%a6)
        done
 snip
        move.l  (%a5),%d0
        cas.l   %d0,%d1,(%a5)
        cas.l   %d2,%d3,(%a6)
        done
 snip
        move.l  (%a0),%d0
        cas.l   %d0,%d1,(%a0)
        cas.w   %d2,%d3,(-1,%a6)
        done
 snip | 16
        move.l  (%a5),%d0
        move.l  (%a6),%d1
        cas2.l  %d0:%d1,%d2:%d3,(%a5):(%a6)
        cas2.w  %d5:%d4,%d2:%d3,(%a5):(%a6)
        done
 snip
        bfins   %d1,(-2,%a5){#3:#27}
        bfset   (-3,%a6){#5:#32}
        done
 snip
        bfextu  (-2,%a5){#7:#32},%d1
        bfclr   (-1,%a5){#1:#13}
        bfchg   (-1,%a6){#1:#32}
        bfffo   (%a1){%d4:%d6},%d2
        done
 snip
        asl.w   (-1,%a5)
        ror.w   (-1,%a6)
        done
 snip | 20
        move16  (%a5)+,(%a6)+
        move.l  -(%a5),%d1
        done
 snip
        move16  (%a2)+,CD-16
        move16  (%a5),AB-16
        done
 snip
        link.w  %a6,#-8
        move.l  %d1,(-4,%a6)
        unlk    %a6
        done
 snip
        link.l  %a5,#-24
        pea     (%a0)
        move.l  (%sp)+,(%a1)
        unlk    %a5
        done
 snip | 24
        bsr.s   1f
        addq.l  #1,%d1
        bra.s   2f
1:      move.l  (%sp),(%a0)
        rts
2:      done
 snip
        pea     (%a0)
        pea     (1f,%pc)
        rtd     #4
        nop
1:      move.w  %ccr,-(%sp)
        done
 snip
        pea     (1f,%pc)
        move.w  #0x1B,-(%sp)
        rtr
        nop
1:      done
 snip
        cmpm.l  (%a0)+,(%a1)+
        cmpm.b  (%a5)+,(%a6)+
        done
 snip | 28
        move.l  ([40,%a5],%d0.l*2,-4),%d1
        move.l  %d1,([-2,%a6],%d3.l)
        done
 snip
        pea     ([-2,%a6],2)
        move.l  (%sp)+,(%a1)
        done
 snip
        clr.l   (%a0)
        st      (%a5)
        clr.w   (-1,%a6)
        done
 snip
        mulu.l  (%a0),%d1:%d2
        or.l    #1,(%a1)
        move.l  #1000,%d4
        divul.l (%a1),%d5:%d4
        done
 snip | 32
        cmp2.l  (-4,%a5),%d1
        scs     %d3
        seq     %d4
        tst.l   %d1
        done
 snip
        movep.l %d1,(-3,%a5)
        movep.w (-1,%a5),%d2
        done
 snip
        fmove.d %fp0,(-4,%a5)
        fmul.d  (-4,%a5),%fp1
        fmove.x %fp1,(-6,%a6)
        done
 snip
        fdiv.x  %fp3,%fp2
        fmove.s %fp2,(%a0)
        fsqrt.x %fp0,%fp0
        fmove.d %fp0,(-4,%a6)
        done
 snip | 36
        fmovem.x %fp0-%fp3,-(%sp)
        fmovem.x (%sp)+,%fp0/%fp1
        done
 snip
        fmove.x %fp0,(-6,%a5)
        fmove.x (-6,%a5),%fp3
        fmove.l %fp2,(%a1)
        done
 snip
        move.l  (%a4),(%a1)
        done
 snip
        move.w  (%a4),(-1,%a5)
        move.l  (%a0),%d1
        done
 snip | 40
        moveq   #7,%d0
1:      move.l  (%a0)+,(%a1)+
        dbra    %d0,1b
        done
 snip
        move.b  %d1,(-1,%a5)
        move.l  (%a1),%d2
        move.b  %d2,(%a5)
        eor.l   %d2,(-4,%a6)
        move.w  (-2,%a6),%d3
        done
 snip
        tst.w   (-1,%a5)
        bpl.s   1f
        move.l  %d1,(%a1)
        bra.s   2f
1:      move.l  %d2,(%a1)
2:      done
 snip
        move.w  (-1,%a5),%ccr
        move.w  %ccr,(-1,%a6)
        done
 snip | 44
        move.l  (%sp)+,(%a0)
        move.l  (%a1),-(%sp)
        move.l  (%a0),-(%sp)
        done
 snip 0x2010
        moves.l (%a0),%d1
        moves.l %d1,(%a1)
        moves.w %d2,(-1,%a5)
        done
 snip 0x2010
        move.l  (%a0),(%a1)
        movem.l %d0-%d7,-(%a6)
        move16  (%a5)+,(%a6)+
        done
 snip 0x2010
        moves.l %d1,-(%a5)
        moves.b (%a5)+,%d0
        cas.l   %d2,%d3,(%a6)
        done
