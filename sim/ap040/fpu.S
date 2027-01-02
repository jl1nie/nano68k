| The FPU's side of the 68040's software package (M68040FPSP): three faults found on AP68040 b16aa6a
| (tools/ap68040/fpu.patch). Runs in tb_ap040.sv, supervisor only; checks and failures are recorded as in checks.S.
|  1. A denormal memory operand in the FSAVE frame: a single or double one is STAG 5 with the fraction in place, not
|     normalized (get_op.sa, src_sd_dnrm); an extended one of an unimplemented instruction is STAG 4 and as it is
|     (get_op.sa, src_ex_dnrm).
|  2. A frame with E1 or E3 restored for an instruction the hardware does not have, or for a store, with that
|     exception enabled, is taken at the next FPU instruction (gen_except.sa).
|  3. An access error on the destination of an FPU store that writes nothing (unsupported data type, enabled SNAN)
|     leaves the handler's own stores alone.
        .equ KSP,0x7E00
        .equ V,0x7000
        .equ NCHECK,V
        .equ NFAIL,V+4
        .equ NF,V+8             | access errors
        .equ VEC,V+12           | last FPU or F-line exception
        .equ NVEC,V+16          | and how many
        .equ EA,V+20            | its frame's third long
        .equ GOT,V+24
        .equ MARK,V+28
        .equ NWB,V+32
        .equ FR,0x7100          | the frame FSAVE wrote, 25 longs
        .equ LOG,0x18000
        .equ ROOT,0x10000
        .equ PTRS,0x10200
        .equ PT,0x10400
        .equ PH,0x20000
        .equ T,0x01000000
        .equ DEVDONE,0xF0080C

        .macro is want,got
        move.l  \got,GOT
        addq.l  #1,NCHECK
        cmpi.l  #\want,GOT
        beq     99f
        bsr     failed
        .long   \want
99:
        .endm
        .macro masked want,mask,got
        move.l  \got,%d0
        and.l   #\mask,%d0
        is      \want,%d0
        .endm
        .macro fresh            | no frame, no pending exception, no enables, nothing counted
        clr.l   -(%sp)
        frestore (%sp)+
        fmove.l #0,%fpcr
        fmove.l #0,%fpsr
        clr.l   NF
        clr.l   VEC
        clr.l   NVEC
        clr.l   EA
        .endm
        .macro absent page      | of T, until the access error handler maps it
        move.l  #0,PT+4*\page
        pflusha
        .endm

        .text
        .globl start
vec:    .long KSP,start,berr
        .rept 8
        .long other
        .endr
        .long fptrap            | 11: F-line
        .rept 36
        .long other
        .endr
        .rept 8
        .long fptrap            | 48 to 55
        .endr
        .rept 200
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
        move.l  #0xA020,%d0
        movec   %d0,%itt0
        movec   %d0,%dtt0
        move.l  #PTRS+3,ROOT
        move.l  #PT+3,PTRS+4*0x40
        move.l  #ROOT,%d0
        movec   %d0,%urp
        movec   %d0,%srp
        pflusha
        move.l  #0x8000,%d0
        movec   %d0,%tc
        move.l  #0x80008000,%d0
        movec   %d0,%cacr

| 1. operands in the frame: the hardware's instructions (vector 55) and the others' (F-line)
        .macro operand op,fmt,a,b,c,vector
        fresh
        move.l  #\a,0x6000
        move.l  #\b,0x6004
        move.l  #\c,0x6008
        \op\fmt 0x6000,%fp1
        nop
        is      \vector,VEC
        .endm
        .macro busy stag,ex,hi,lo              | an unsupported data type frame
        is      0x41600000,FR
        masked  \stag,0xE0000000,FR+4*15
        masked  \ex,0x80000000,FR+4*22
        is      \hi,FR+4*23
        is      \lo,FR+4*24
        .endm
        .macro unimp stag,ex,hi,lo             | an unimplemented instruction frame
        is      0x41300000,FR
        masked  \stag,0xE0000000,FR+4*3
        masked  \ex,0x80000000,FR+4*10
        is      \hi,FR+4*11
        is      \lo,FR+4*12
        .endm
        operand fmove,.s,0x80400000,0,0,55
        busy    0xA0000000,0x80000000,0x40000000,0
        operand fadd,.d,0x00000000,0x00000001,0,55
        busy    0xA0000000,0,0,0x800
        operand fmove,.x,0,0,0x100,55
        busy    0x80000000,0,0,0x100
        operand fsin,.s,0x80400000,0,0,11
        unimp   0xA0000000,0x80000000,0x40000000,0
        operand fsin,.d,0x00080000,0,0,11
        unimp   0xA0000000,0,0x40000000,0
        operand fsin,.x,0x80000000,0,0x100,11
        unimp   0x80000000,0x80000000,0,0x100
        is      0x80000000,FR+4*10

| 2. an enabled exception reported by FRESTORE for fsin, and for a packed store
        .macro report word,bit,command         | E1 or E3 set in the frame FSAVE wrote, then restored
        or.l    #\bit,FR+4*\word
        .ifnb \command
        move.l  #\command,FR+4*4
        .endif
        fmove.l #0x400,%fpcr                   | DZ enabled
        fmove.l #0x400,%fpsr                   | and set
        .endm
        .macro restore words
        lea     FR+4*\words,%a0
        moveq   #\words-1,%d0
97:     move.l  -(%a0),-(%sp)
        dbra    %d0,97b
        frestore (%sp)+
        .endm
        .macro taken                           | by the next FPU instruction, once
        fmove.l %fpsr,%d1
        fnop
        is      50,VEC
        is      1,NVEC
        .endm
        fresh
        fsin.x  %fp0,%fp1
        nop
        is      0x41300000,FR
        clr.l   NVEC
        clr.l   VEC
        report  6,0x04000000                   | E1
        restore 13
        taken
        fresh
        fsin.x  %fp0,%fp1
        nop
        clr.l   NVEC
        clr.l   VEC
        report  6,0x02000000                   | E3
        restore 13
        taken
        fresh                                  | a store's command: FMOVE.P FP1,<ea>{#17}
        fsin.x  %fp0,%fp1
        nop
        clr.l   NVEC
        clr.l   VEC
        report  6,0x04000000,0x6C910000
        restore 13
        taken
        fresh                                  | the enable cleared: nothing is taken
        fsin.x  %fp0,%fp1
        nop
        clr.l   NVEC
        clr.l   VEC
        report  6,0x04000000
        fmove.l #0,%fpcr
        restore 13
        fmove.l %fpsr,%d1
        fnop
        is      0,NVEC

| 3. the destination's page is absent: one access error, then the instruction's own exception
        .macro store vector,ea,mn,args:vararg
        absent  0
        absent  1
        clr.l   MARK
        move.l  #\ea,%a0
        nop
        \mn \args
        nop
        is      0x600DF00D,MARK                | the handler's stores arrived
        is      2,NF
        is      \vector,VEC
        is      1,NVEC
        is      \ea,EA
        is      0,NWB
        .endm
        fresh
        fmove.l #0,%fpsr
        move.l  #0,0x6000
        move.l  #0,0x6004
        move.l  #0x100,0x6008
        fmovem.x 0x6000,%fp1                   | an extended denormal
        store   55,T+0x0FFC,fmove.x,%fp1,(%a0)
        fresh
        fmove.l #3,%fp0
        store   55,T+0x0FFC,fmove.p,%fp0,(%a0){#17}
        fresh
        move.l  #0x7FFF0000,0x6000
        move.l  #0x80000000,0x6004             | a signalling NAN
        move.l  #1,0x6008
        fmovem.x 0x6000,%fp1
        fmove.l #0x4000,%fpcr
        absent  0
        absent  1
        clr.l   MARK
        move.l  #T+0x0FFE,%a0
        nop
        fmove.l %fp1,(%a0)
        nop
        is      0x600DF00D,MARK
        is      2,NF
        is      54,VEC
        is      1,NVEC

        cpusha  %bc
        move.l  #1,DEVDONE
        bra     .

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

other:  move.w  6(%sp),%d0              | nothing else is expected: end here, the count stays short
        and.l   #0xFFF,%d0
        move.l  %d0,VEC
        cpusha  %bc
        move.l  #1,DEVDONE
        bra     .

| FPU and F-line exceptions: note the vector and take the frame
fptrap: movem.l %d0/%a0-%a1,-(%sp)
        move.w  12+6(%sp),%d0
        and.l   #0xFFF,%d0
        lsr.l   #2,%d0
        move.l  %d0,VEC
        addq.l  #1,NVEC
        move.l  12+8(%sp),EA
        fsave   -(%sp)
        move.l  %sp,%a0
        lea     FR,%a1
        moveq   #0,%d0
        move.b  1(%a0),%d0
        lsr.w   #2,%d0                  | long words after the first
1:      move.l  (%a0)+,(%a1)+
        dbra    %d0,1b
        move.l  %a0,%sp
        movem.l (%sp)+,%d0/%a0-%a1
        rte

| access error: map the page of the fault address
berr:   movem.l %d0-%d1/%a0,-(%sp)
        addq.l  #1,NF
        move.l  #0x600DF00D,MARK
        move.w  12+14(%sp),%d0          | write-back status 3, 2 and 1
        or.w    12+16(%sp),%d0
        or.w    12+18(%sp),%d0
        and.l   #0x80,%d0
        or.l    %d0,NWB
        move.l  12+20(%sp),%d0
        btst    #3,12+12(%sp)           | SSW bit 11: the access's second page
        beq     1f
        add.l   #0xFFF,%d0
1:      and.l   #0xFFFFF000,%d0
        move.l  %d0,%a0
        sub.l   #T,%d0
        move.l  %d0,%d1
        add.l   #PH+0x21,%d0
        lsr.l   #8,%d1
        lsr.l   #2,%d1
        move.l  %d0,(PT,%d1.l)
        pflusha
        cmpi.l  #8,NF
        bhi     other
        movem.l (%sp)+,%d0-%d1/%a0
        rte
