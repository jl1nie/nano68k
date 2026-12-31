| Frames, bus errors, privilege, page protection, PTEST, PFLUSH and cache checks for a 68040.
| Contract: docs/m0/ap68040-acceptance.md. Runs in tb_ap040.sv. A failure records the place, wanted and got.
        .equ PARAM,0x7F00               | first long: 1, 2 or 3 ends in a double fault instead
        .equ KSP,0x7E00
        .equ V,0x7000
        .equ NCHECK,V
        .equ NFAIL,V+4
        .equ NF,V+8                     | access errors since "clear"
        .equ VEC,V+12                   | other exception: vector offset and its program counter
        .equ EPC,V+16
        .equ ESC,V+20                   | where an exception continues; 0: repair and return
        .equ CSP,V+24
        .equ FIXAT,V+28
        .equ FIXVAL,V+32
        .equ TMP,V+36
        .equ NEST,V+40                  | the handler reads here first
        .equ GOT,V+44
        .equ FR,0x7100                  | the first frame
        .equ LOG,0x18000
        .equ ROOT,0x10000
        .equ PTRS,0x10200
        .equ KPT,0x10400                | 0..3FFFF for user code
        .equ PT,0x10500                 | test pages
        .equ PT2,0x10600                | the same pages below other pointers
        .equ PH,0x20000
        .equ T,0x01000000
        .equ T2,0x01040000              | normal, write-protected and missing pointers
        .equ T3,0x01080000
        .equ T4,0x010C0000
        .equ T5,0x01100000              | page table not on the bus
        .equ TROOT,0x04000000           | root entry not valid
        .equ DEV,0xF00000
        .equ DEVDONE,0xF0080C
        .equ LOGPORT,0xF00100           | the bench checks that 1, 2, 3 ... arrive

        .macro is want,got              | long compare
        move.l  \got,GOT
        addq.l  #1,NCHECK
        cmpi.l  #\want,GOT
        beq     99f
        bsr     failed
        .long   \want
99:
        .endm
        .macro bits want,mask,got       | word
        move.w  \got,GOT+2
        clr.w   GOT
        and.w   #\mask,GOT+2
        is      \want,GOT
        .endm
        .macro map slot,desc
        move.l  #\desc,PT+4*\slot
        pflusha
        .endm
        .macro behind addr,data         | the device writes memory, unseen by the caches
        move.l  \addr,T+0x7810
        move.l  \data,T+0x7814
        nop
        .endm
        .macro stale desc,op,scope      | a whole cache of lines is loaded, changed in memory, then given up
        map     1,PH+0x1000+\desc
        cpusha  %dc
        add.l   #0x01000000,%d5
        lea     T+0x1000,%a0
        move.w  #255,%d2
1:      move.l  (%a0),%d3
        lea     (16,%a0),%a0
        dbra    %d2,1b
        lea     PH+0x1008,%a1
        move.w  #255,%d2
1:      move.l  %a1,%d3
        add.l   %d5,%d3
        behind  %a1,%d3
        lea     (16,%a1),%a1
        dbra    %d2,1b
        bsr     newer
        move.l  %d4,%d6
        lea     PH+0x1000,%a1
        .ifc \scope,line
        move.w  #255,%d2
1:      \op    %dc,(%a1)
        lea     (16,%a1),%a1
        dbra    %d2,1b
        .else
        .ifc \scope,page
        \op    %dc,(%a1)
        .else
        \op    %dc
        .endif
        .endif
        bsr     newer
        is      0,%d6                   | before: all from the cache
        is      256,%d4                 | after: all from memory
        .endm
        .macro clear at=0,val=0         | expect a fault that is repaired by writing val
        clr.l   NF
        clr.l   VEC
        clr.l   ESC
        move.l  #\at,FIXAT
        move.l  #\val,FIXVAL
        .endm
        .macro escape to
        clr.l   NF
        clr.l   VEC
        move.l  #\to,ESC
        .endm
        .macro user
        nop
        move.l  %sp,CSP
        clr.w   -(%sp)
        pea     98f
        clr.w   -(%sp)
        rte
98:
        .endm
        .macro super
        trap    #0
        .endm
        .macro priv op,args:vararg
        escape  96f
        user
97:     \op    \args
        nop
        trap    #1
96:     is      0x20,VEC
        is      97b,EPC
        .endm
| one access that faults once: frame, then the repaired result
        .macro frame slot,bad,good,ssw,mask,fa,op,args:vararg
        map     \slot,\bad
        clear   PT+4*\slot,\good
        user
95:     \op    \args
        super
        is      1,NF
        bits    \ssw,\mask,FR+12
        is      \fa,FR+20
        is      95b,FR+2
        bits    0x7008,0xFFFF,FR+6
        bits    0,0xFFFF,FR
        .endm

        .text
        .globl start
vec:    .long KSP,start,berr
        .rept 29
        .long other
        .endr
        .long trap0
        .rept 223
        .long other
        .endr
start:  move.w  #0x2700,%sr
        lea     KSP,%sp
        cinva   %bc
        moveq   #0,%d0
        movec   %d0,%vbr
        movec   %d0,%tc
        movec   %d0,%itt1
        movec   %d0,%dtt1
        lea     V,%a0
        moveq   #63,%d1
1:      clr.l   (%a0)+
        dbra    %d1,1b
        lea     ROOT,%a0
        move.w  #0x1FF,%d1
1:      clr.l   (%a0)+
        dbra    %d1,1b
        lea     PH,%a0
        move.w  #0x3FFF,%d1
1:      move.l  %a0,(%a0)+              | every long holds its address
        dbra    %d1,1b
        move.l  #0xA000,%d0
        movec   %d0,%itt0
        movec   %d0,%dtt0
        move.l  #PTRS+3,ROOT
        move.l  #KPT+3,PTRS
        move.l  #PT+3,PTRS+4*0x40
        move.l  #PT+3,PTRS+4*0x41
        move.l  #PT+7,PTRS+4*0x42       | write-protected for the whole table
        move.l  #0x00300003,PTRS+4*0x44
        lea     KPT,%a0
        move.l  #0x21,%d0
        moveq   #63,%d1
1:      move.l  %d0,(%a0)+
        add.l   #0x1000,%d0
        dbra    %d1,1b
        move.l  #ROOT,%d0
        movec   %d0,%urp
        movec   %d0,%srp
        pflusha
        move.l  #0x8000,%d0
        movec   %d0,%tc
        move.l  #0x80008000,%d0
        movec   %d0,%cacr
        lea     0x1F000,%a0
        move.l  %a0,%usp
        moveq   #1,%d0
        movec   %d0,%sfc
        movec   %d0,%dfc
        map     0,PH+0x0001
        map     1,PH+0x1001
        map     2,PH+0x2001
        map     3,PH+0x3001
        move.l  PARAM,%d0
        cmpi.l  #1,%d0
        beq     dead1
        cmpi.l  #2,%d0
        beq     dead2
        cmpi.l  #3,%d0
        beq     dead3

| ---- frames
        frame   1,0,PH+0x1001,0x0501,0xFFFF,T+0x1010,move.l,T+0x1010,%d0
        is      PH+0x1010,%d0
        frame   1,0,PH+0x1001,0x0541,0xFFFF,T+0x1012,move.w,T+0x1012,%d0
        frame   1,0,PH+0x1001,0x0521,0xFFFF,T+0x1013,move.b,T+0x1013,%d0
        moveq   #0x55,%d1
        frame   1,0,PH+0x1001,0x0401,0xFFFF,T+0x1020,move.l,%d1,T+0x1020
        is      0x55,PH+0x1020
        frame   1,PH+0x1005,PH+0x1001,0x0421,0xFFFF,T+0x1025,move.b,%d1,T+0x1025
        is      0x00551020+4,PH+0x1024
        frame   1,PH+0x1081,PH+0x1001,0x0441,0xFFFF,T+0x1028,move.w,%d1,T+0x1028
        frame   0,0,PH+0x0001,0x0501,0xFFFF,T+0x0FFE,move.l,T+0x0FFE,%d0
        frame   1,0,PH+0x1001,0x0D01,0xFFFF,T+0x0FFE,move.l,T+0x0FFE,%d0
        is      0x0FFC0002,%d0
        frame   1,0,PH+0x1001,0x0C01,0xFFFF,T+0x0FFF,move.l,%d1,T+0x0FFF
        frame   1,0,PH+0x1001,0x0C41,0xFFFF,T+0x0FFF,move.w,%d1,T+0x0FFF
        frame   1,PH+0x1005,PH+0x1001,0x0001,0x0007,T+0x1030,tas,T+0x1030
        bits    0x0400,0x0400,FR+12
        move.w  FR+12,%d0               | a locked read must not look like a plain read
        and.w   #0x300,%d0
        cmpi.w  #0x100,%d0
        sne     %d0
        bits    0xFF,0xFF,%d0
        | this CPU restarts most MOVEMs and continues only the indexed ones
        frame   1,0,PH+0x1001,0x0501,0x0507,T+0x1000,movem.l,T+0x0FF8,%d2-%d5
        lea     T+0x0FF8,%a0
        moveq   #0,%d0
        frame   1,0,PH+0x1001,0x1501,0x1507,T+0x1000,movem.l,(%a0,%d0.l),%d2-%d5
        | code
        move.w  #0x4E75,PH+0x1040       | rts
        move.w  #0x4E71,PH+0x0FFE       | nop, runs into the next page
        move.w  #0x4E75,PH+0x1000
        cpusha  %bc
        map     1,0
        clear   PT+4,PH+0x1001
        user
        jsr     T+0x1040
        super
        is      1,NF
        bits    0x0502,0xFF9F,FR+12
        is      T+0x1040,FR+20
        is      T+0x1040,FR+2
        map     1,0
        clear   PT+4,PH+0x1001
        user
        jsr     T+0x0FFE
        super
        is      1,NF
        bits    0x0502,0x059F,FR+12
        is      T+0x1000,FR+2
        | a fault inside the handler of a fault
        map     1,0
        map     2,0
        clear   PT+4,PH+0x1001
        move.l  #T+0x2010,NEST
        user
        move.l  T+0x1010,%d0
        super
        is      2,NF
        is      PH+0x1010,%d0
        is      PH+0x2010,%d7
| ---- refused accesses leave no trace
        map     1,PH+0x1081             | supervisor page
        escape  1f
        user
        move.l  T+0x1010,%d0
        super
1:      is      1,NF
        bits    0x0501,0xFFFF,FR+12
        pflusha                         | so that the write itself searches the table
        escape  1f
        user
        move.l  %d1,T+0x1010
        super
1:      is      1,NF
        bits    0x0401,0xFFFF,FR+12
        is      PH+0x1010,PH+0x1010
        bits    0,0x10,PT+6
        escape  1f
        user
        jsr     T+0x1040
        super
1:      is      1,NF
        clear
        moveq   #5,%d0
        movec   %d0,%sfc
        moves.l T+0x1010,%d0
        is      PH+0x1010,%d0
        is      0,NF
        move.l  T+0x1014,%d0            | plain supervisor access
        is      PH+0x1014,%d0
        moveq   #1,%d0
        movec   %d0,%sfc
        escape  1f
        moves.l T+0x1010,%d0            | with the user's rights
1:      is      1,NF
        map     1,PH+0x1005             | write-protected
        clear
        user
        move.l  T+0x1010,%d0
        super
        is      0,NF
        bits    0x08,0x18,PT+6          | used, not modified
        pflusha                         | so that the write itself searches the table
        escape  1f
        user
        clr.l   T+0x1010
        super
1:      is      1,NF
        bits    0x08,0x18,PT+6
        pflusha
        escape  1f
        move.l  %d1,T+0x1010            | supervisor too
1:      is      1,NF
        bits    0x0405,0xFFFF,FR+12
        is      PH+0x1010,PH+0x1010
        bits    0x08,0x18,PT+6
        map     1,PH+0x1001
        clear
        move.l  T2+0x1010,%d0
        is      0,NF
        map     1,PH+0x1001
        escape  1f
        move.l  %d1,T3+0x1010           | protected one level up
1:      is      1,NF
        bits    0x08,0x18,PT+6
        clear
        move.l  T3+0x1010,%d0
        is      0,NF
        bits    0x08,0x18,PT+6
        move.l  %d1,T2+0x1018
        bits    0x18,0x18,PT+6
        map     1,PH+0x1001             | read first: the write then finds the page in the ATC
        clear
        move.l  T2+0x1018,%d0
        is      0,NF
        bits    0x08,0x18,PT+6
        move.l  %d1,T2+0x1018
        bits    0x18,0x18,PT+6
        map     1,PH+0x1001             | the same in user mode
        clear
        user
        move.l  T+0x1018,%d0
        super
        is      0,NF
        bits    0x08,0x18,PT+6
        user
        move.l  %d1,T+0x1018
        super
        is      0,NF
        bits    0x18,0x18,PT+6
        map     1,PH+0x1001             | and TAS
        clear
        move.l  T2+0x1018,%d0
        tas     T2+0x1018
        bits    0x18,0x18,PT+6
        move.l  %d1,T2+0x1018
        escape  1f
        move.l  T4+0x1010,%d0           | no table
1:      bits    0x0505,0xFFFF,FR+12
        escape  1f
        move.l  TROOT,%d0
1:      is      1,NF
        escape  1f
        move.l  T5+0x1010,%d0           | table search ends in a bus error
1:      is      1,NF
        bits    0x0505,0xFFFF,FR+12
        move.l  #PH+0x3001,TMP          | indirect descriptor
        map     1,TMP+2
        move.l  T+0x1010,%d0
        is      PH+0x3010,%d0
        bits    0x08,0x18,TMP+2
        map     1,PH+0x1001
| ---- bus errors; 300000 is not on the bus, 1FE008 fails when read
        map     4,0x300041
        map     5,0x1FE001
        map     6,0x1FE041
        escape  1f
        user
2:      move.l  T+0x4010,%d0
        super
1:      is      1,NF
        bits    0x0101,0xFFFF,FR+12
        is      T+0x4010,FR+20
        is      2b,FR+2
        escape  1f
        user
        move.w  %d1,T+0x4012
        nop
        super
1:      is      1,NF
        bits    0x0041,0xFFFF,FR+12
        is      T+0x4012,FR+20
        escape  1f
        user
        jsr     T+0x4020
        super
1:      is      1,NF
        bits    0x0102,0xFF9F,FR+12
        move.l  #0x11112222,0x1FE000
        cpusha  %dc
        clear
        move.l  T+0x5000,%d0            | only a later part of the line fails
        nop
        is      0x11112222,%d0
        is      0,NF
        escape  1f
        move.l  T+0x5008,%d0
1:      is      1,NF
        bits    0x0105,0xFF9F,FR+12
        escape  1f
        move.l  T+0x6008,%d0
1:      bits    0x0105,0xFFFF,FR+12
        clear                            | the CPU still works
        move.l  T+0x1010,%d0
        is      PH+0x1010,%d0
| ---- privileged instructions from user mode
        priv    move.w,%sr,%d0
        priv    move.w,#0x2700,%sr
        priv    or.w,#0x2000,%sr
        priv    and.w,#0xF8FF,%sr
        priv    eor.w,#0x2000,%sr
        priv    rte
        priv    stop,#0x2700
        priv    reset
        priv    move.l,%usp,%a0
        priv    move.l,%a0,%usp
        priv    movec,%vbr,%d0
        priv    movec,%d0,%urp
        priv    movec,%d0,%tc
        priv    movec,%d0,%cacr
        priv    moves.l,(%a0),%d0
        priv    moves.b,%d0,(%a0)
        priv    pflusha
        priv    pflush,(%a0)
        priv    pflushn,(%a0)
        priv    ptestr,(%a0)
        priv    ptestw,(%a0)
        priv    cinva,%bc
        priv    cinvl,%dc,(%a0)
        priv    cpusha,%bc
        priv    cpushp,%ic,(%a0)
        priv    fsave,-(%a0)
        priv    frestore,(%a0)+
| ---- PTEST
        .macro  ptest rw,at,want
        lea     \at,%a0
        ptest\rw (%a0)
        movec   %mmusr,%d0
        is      \want,%d0
        .endm
        clear
        moveq   #1,%d0
        movec   %d0,%dfc
        map     1,PH+0x1009
        ptest   r,T+0x1000,PH+0x1001
        ptest   w,T+0x1000,PH+0x1011
        map     1,PH+0x106D
        ptest   r,T+0x1000,PH+0x1065
        map     1,PH+0x1789
        ptest   r,T+0x1000,PH+0x1781
        map     1,0
        ptest   r,T+0x1000,0
        ptest   r,T5+0x1000,0x800
        ptest   r,TROOT,0
        map     1,PH+0x1001
        moveq   #5,%d0
        movec   %d0,%dfc
        ptest   r,0x20000,3             | transparent
        moveq   #1,%d0
        movec   %d0,%dfc
        is      0,NF
| ---- PFLUSH: a changed descriptor counts after each kind of flush that covers it
        .macro  flush first,second,op,args:vararg
        move.l  #\first,PT+4
        pflusha
        move.l  T+0x1010,%d0
        user
        move.l  T+0x1010,%d0
        super
        move.l  #\second,PT+4
        lea     T+0x1000,%a0
        \op    \args
        .endm
        .macro  sees want
        user
        move.l  T+0x1010,%d6
        super
        is      \want,%d6
        .endm
        flush   PH+0x1001,PH+0x2001,pflusha
        sees    PH+0x2010
        flush   PH+0x1001,PH+0x2001,pflushan
        sees    PH+0x2010
        flush   PH+0x1001,PH+0x2001,pflush,(%a0)
        sees    PH+0x2010
        flush   PH+0x1001,PH+0x2001,pflushn,(%a0)
        sees    PH+0x2010
        flush   PH+0x1401,PH+0x2401,pflusha
        sees    PH+0x2010
        flush   PH+0x1401,PH+0x2401,pflush,(%a0)
        sees    PH+0x2010
        map     1,0                     | a missing page is remembered too
        escape  1f
        move.l  T+0x1010,%d0
1:      is      1,NF
        move.l  #PH+0x1001,PT+4
        moveq   #5,%d0
        movec   %d0,%dfc
        lea     T+0x1000,%a0
        pflush  (%a0)
        moveq   #1,%d0
        movec   %d0,%dfc
        clear
        move.l  T+0x1010,%d0
        is      0,NF
        is      PH+0x1010,%d0
| ---- caches: page 1 copyback, page 2 the same memory uncached
        map     1,PH+0x1021
        move.l  #PH+0x1041,PT+8
        pflusha
        move.l  #0x12340001,T+0x1100
        lea     PH+0x1100,%a0
        cpushl  %dc,(%a0)
        is      0x12340001,T+0x2100
        move.l  #0x12340002,T+0x1100
        cpushp  %dc,(%a0)
        is      0x12340002,T+0x2100
        move.l  #0x12340003,T+0x1100
        cpusha  %dc
        is      0x12340003,T+0x2100
        move.l  #0x12340004,T+0x1100    | an uncached read of a dirty line gets the new data
        is      0x12340004,T+0x2100
        move.l  #0x12340005,T+0x1200
        cpusha  %dc
        move.l  #0x12340006,T+0x1200
        lea     PH+0x1200,%a0
        cinvl   %dc,(%a0)               | thrown away
        is      0x12340005,T+0x1200
        lea     T+0x1300,%a0            | new code
        move.l  #0x70014E75,(%a0)       | moveq #1,d0; rts
        lea     PH+0x1300,%a1
        cpushl  %bc,(%a1)
        jsr     (%a0)
        is      1,%d0
        move.l  #0x70024E75,(%a0)
        cpushl  %bc,(%a1)
        jsr     (%a0)
        is      2,%d0
| ---- a device changes memory below cached lines (a completion ring, for example)
        map     7,DEV+0x41
        moveq   #0,%d5
        stale   0x21,cinvl,line
        stale   0x21,cinvp,page
        stale   0x21,cinva,all
        stale   0x21,cpushl,line
        stale   0x21,cpushp,page
        stale   0x21,cpusha,all
        stale   0x01,cinvl,line
        lea     PH+0x1300,%a1
        lea     T+0x1300,%a0
        behind  %a1,#0x70014E75
        cinvl   %bc,(%a1)
        jsr     (%a0)
        is      1,%d0
        behind  %a1,#0x70024E75
        cinvl   %ic,(%a1)
        jsr     (%a0)
        is      2,%d0
| ---- order of device writes, with cached traffic between them
        lea     T+0x7100,%a0
        lea     T+0x1400,%a1
        moveq   #1,%d1
        moveq   #63,%d2
1:      move.l  %d1,(%a0)
        addq.l  #1,%d1
        move.l  %d1,(%a1)+
        move.l  %d1,(%a0)
        move.l  (0x3FC,%a1),%d3
        addq.l  #1,%d1
        dbra    %d2,1b
        nop
        is      0,NF
        is      0,VEC
finish: cpusha  %bc
        move.l  #1,DEVDONE
        bra     .

dead1:  move.l  #0x300000,%d0           | the frame cannot be written
        move.l  %d0,%sp
        move.l  T4,%d0
        bra     finish
dead2:  move.l  #0x300000,%d0           | the vector cannot be read
        movec   %d0,%vbr
        move.l  T4,%d0
        bra     finish
dead3:  move.l  #0x300000,8             | the handler cannot be read
        move.l  T4,%d0
        bra     finish

newer:  lea     T+0x1008,%a0            | d4: lines that show the device's data of this round
        lea     PH+0x1008,%a1
        moveq   #0,%d4
        move.w  #255,%d2
1:      move.l  %a1,%d3
        add.l   %d5,%d3
        cmp.l   (%a0),%d3
        bne     2f
        addq.l  #1,%d4
2:      lea     (16,%a0),%a0
        lea     (16,%a1),%a1
        dbra    %d2,1b
        rts

failed: movem.l %d0/%a0/%a1,-(%sp)
        move.l  NFAIL,%d0
        addq.l  #1,NFAIL
        lsl.l   #4,%d0
        lea     LOG,%a0
        add.l   %d0,%a0
        move.l  12(%sp),%a1
        move.l  %a1,(%a0)+
        move.l  (%a1)+,(%a0)+
        move.l  GOT,(%a0)
        move.l  %a1,12(%sp)
        movem.l (%sp)+,%d0/%a0/%a1
        rts
trap0:  move.l  2(%sp),TMP
        move.l  CSP,%sp
        jmp     ([TMP])
other:  move.l  2(%sp),EPC
        clr.w   VEC
        move.w  6(%sp),VEC+2
        and.w   #0xFFF,VEC+2
        tst.l   ESC
        beq     finish
        move.l  CSP,%sp
        jmp     ([ESC])
berr:   movem.l %d0/%a0/%a1,-(%sp)
        tst.l   NF
        bne     2f
        lea     12(%sp),%a0
        lea     FR,%a1
        moveq   #14,%d0
1:      move.l  (%a0)+,(%a1)+
        dbra    %d0,1b
2:      addq.l  #1,NF
        cmpi.l  #20,NF
        bhi     finish
        tst.l   ESC
        bne     4f
        tst.l   NEST
        beq     3f
        move.l  NEST,%a0
        clr.l   NEST
        move.l  FIXAT,%a1
        movem.l FIXAT,%d0/%d7
        movem.l %d0/%d7,-(%sp)
        move.l  #PT+8,FIXAT
        move.l  #PH+0x2001,FIXVAL
        move.l  (%a0),%d7
        move.l  (%sp)+,FIXAT
        move.l  (%sp)+,FIXVAL
3:      move.l  FIXAT,%a0
        move.l  FIXVAL,(%a0)
        pflusha
        movem.l (%sp)+,%d0/%a0/%a1
        rte
4:      btst    #5,12(%sp)              | escape; from user mode CSP is valid, else unwind this frame
        bne     5f
        move.l  CSP,%sp
        jmp     ([ESC])
5:      lea     12+60(%sp),%sp
        jmp     ([ESC])
        .section .param,"a"
        .long   0,0,0,0
