| MMU, bus error and restart checks on the real CPU. Runs in tb_fault.sv, which
| describes the test devices. Contract: docs/system/nano.md, acceptance step 1.
        .equ DEV,0x40000000
        .equ SIDE,DEV+0xFFE             | returns a new number on every read
        .equ SIDES,DEV+2                | how often it was read
        .equ PLAIN,DEV+4                | word register, a byte write is a bus error
        .equ ARM,DEV+6                  | skip<<8 | errors for the window below
        .equ STEP,DEV+10
        .equ VARIANT,DEV+12
        .equ WATCH,DEV+16               | RAM page to watch; reads and writes follow
        .equ WIN,0x51000000             | 8 KiB of RAM that can give bus errors
        .equ NOWHERE,0x50000000
        .equ SROOT,0x10000
        .equ SLOW,0x11000
        .equ TESTTAB,0x12000
        .equ STEST,TESTTAB+4*0x20       | entries for the test pages
        .equ UROOT,0x13000
        .equ ULOW,0x14000
        .equ P1,0x18000
        .equ P2,0x19000
        .equ P3,0x1A000
        .equ UCODE,0x1B000
        .equ TOP,0x1F000
        .equ T,0x820000                 | test pages. No other page shares their ATC slots
        .equ BADTAB,0xC00000            | its page table is not on the bus
        .equ WINTAB,0x1400000           | its page table is in the window
        .equ V,0xF800                   | variables
        .equ ACTION,V                   | 0 fail, 1 repair, 2 retry, 3 escape
        .equ FIXAT,V+4
        .equ FIXVAL,V+8
        .equ POKEAT,V+12
        .equ POKEVAL,V+16
        .equ ESCPC,V+20
        .equ ESCSP,V+24
        .equ NFAULT,V+28
        .equ TYPE,V+32                  | 1 MMU fault, 2 bus error
        .equ VA,V+36
        .equ SSW,V+40
        .equ PSR,V+44
        .equ FPC,V+48
        .equ FMT,V+52

        .macro step n
        move.w  #\n,STEP
        .endm
        .macro eq want,where
        cmpi.l  #\want,\where
        bne     fail
        .endm
        .macro eqw want,where
        cmpi.w  #\want,\where
        bne     fail
        .endm
        .macro map slot,desc             | test page
        move.l  #\desc,STEST+4*\slot
        pflusha
        .endm
        .macro repair at,val
        clr.l   NFAULT
        move.l  #\at,FIXAT
        move.l  #\val,FIXVAL
        move.l  #1,ACTION
        .endm
        .macro retry
        clr.l   NFAULT
        move.l  #2,ACTION
        .endm
        .macro escape to
        clr.l   NFAULT
        move.l  #\to,ESCPC
        move.l  %sp,ESCSP
        move.l  #3,ACTION
        .endm
        .macro fault type,va             | exactly one fault of this kind
        eq      1,NFAULT
        eq      \type,TYPE
        eq      \va,VA
        eqw     0xB008,FMT
        .endm
        .macro ptest op,fc,at,want
        lea     \at,%a0
        \op     #\fc,(%a0),#7
        pmove   %psr,PSR
        eqw     \want,PSR
        .endm

        .text
        .org    0
        .long   0xF000,start,buserr
        .rept   29
        .long   fail
        .endr
        .long   trap0
        .org    0x400
start:  lea     V,%a0
        moveq   #15,%d0
1:      clr.l   (%a0)+
        dbra    %d0,1b
        step    1                        | bus errors without translation
        escape  1f
        move.l  NOWHERE,%d0
        bra     fail
1:      eq      1,NFAULT
        eq      NOWHERE,VA
        eqw     0xB008,FMT
        move.w  #0x1234,PLAIN
        escape  1f
        move.b  #0x55,PLAIN
        bra     fail
1:      eq      1,NFAULT
        eqw     0x1234,PLAIN

        step    2                        | tables, translation on
        .ifdef  KERNEL
        move.l  #busaddrerr2030,8
        .endif
        lea     SLOW,%a0                 | the bench clears 10000-14FFF
        moveq   #0x19,%d1
        moveq   #31,%d0
1:      move.l  %d1,(%a0)+
        addi.l  #0x1000,%d1
        dbra    %d0,1b
        move.l  #SLOW+2,SROOT
        move.l  #TESTTAB+2,SROOT+8
        move.l  #0x60000002,SROOT+12
        move.l  #ULOW+2,UROOT
        move.l  #P2+1,ULOW+4*8           | user page 8000
        move.l  #UCODE+1,ULOW+4*16       | user page 10000
        move.l  #0x55550001,P2
        move.l  #0xAAAA0002,0x8000
        lea     srp_v,%a0
        pmove   (%a0),%srp
        lea     crp_v,%a0
        pmove   (%a0),%crp
        lea     tt0_v,%a0
        pmove   (%a0),%tt0
        move.w  VARIANT,%d7
        cmpi.w  #7,%d7
        beq.s   1f
        cmpi.w  #1,%d7
        bhi     halts
1:
        lea     tc_v,%a0
        pmove   (%a0),%tc
        tst.w   %d7
        bne     nested
        pmove   %tc,PSR
        eq      0x82C0AA00,PSR
        pmove   %srp,PSR
        eq      SROOT,PSR+4
        pmove   %crp,PSR
        eq      UROOT,PSR+4

        step    3                        | supervisor and user space, MOVES
        moveq   #1,%d0
        movec   %d0,%sfc
        movec   %d0,%dfc
        eq      0xAAAA0002,0x8000
        lea     0x8000,%a1
        moves.l (%a1),%d1
        eq      0x55550001,%d1
        move.l  #0x55550003,%d1
        moves.l %d1,(%a1)
        eq      0x55550003,P2
        eq      0xAAAA0002,0x8000
        eq      P2+0x19,ULOW+4*8
        repair  ULOW+4*9,P1+1            | MOVES to a missing user page
        move.l  #0x01020304,%d1
        lea     0x9000,%a1
        moves.l %d1,(%a1)
        fault   1,0x9000
        eqw     0x0101,SSW               | data, write, long, user data
        eq      0x01020304,P1
        lea     ucode,%a0
        lea     UCODE,%a1
        moveq   #(ucode_end-ucode)/2-1,%d0
1:      move.w  (%a0)+,(%a1)+
        dbra    %d0,1b
        lea     0x9100,%a0
        move.l  %a0,%usp
        move.l  #ULOW,%a2
        repair  ULOW+4*17,TOP+1          | user fetch from a missing page
        move.l  #0x705B4E75,TOP          | moveq #0x5b,%d0; rts
        clr.w   -(%sp)
        move.l  #0x10000,-(%sp)
        clr.w   -(%sp)
        rte
trap0:  addq.l  #8,%sp
        fault   1,0x11000
        eq      0x5B,%d0
        eq      0x55550003,%d1
        eq      0x77778888,P2+0x10

        step    4                        | PTEST results, tables untouched
        move.l  #P1+1,STEST              | good, not used
        move.l  #P1+0x11,STEST+4         | modified
        move.l  #P1+5,STEST+8            | protected
        clr.l   STEST+12
        pflusha
        ptest   ptestr,5,T,2
        ptest   ptestw,5,T,2
        ptest   ptestr,5,T+0x1234,0x202
        ptest   ptestr,5,T+0x2000,0x802
        ptest   ptestw,5,T+0x2FFF,0x802
        ptest   ptestr,5,T+0x3000,0x402
        ptest   ptestr,5,0x1000000,0x401
        ptest   ptestr,1,T,0x401
        ptest   ptestr,1,0x9000,0x202
        ptest   ptestr,5,DEV,0x401       | the transparent range is not consulted
        eq      P1+1,STEST
        eq      P1+5,STEST+8
        eq      TESTTAB+2,SROOT+8
        ptest   ptestr,5,BADTAB,0x8402
        lea     PSR,%a0
        move.l  #0x02020000,(%a0)
        pmove   (%a0),%psr
        clr.l   (%a0)
        pmove   %psr,(%a0)
        eqw     0x0202,PSR

        step    5                        | every flush form shows a new mapping
        move.l  #0x11111111,P1
        move.l  #0x22222222,P2
        .macro  flushed how
        map     0,P1+1
        eq      0x11111111,T
        move.l  #P2+1,STEST
        lea     T,%a0
        \how
        eq      0x22222222,T
        .endm
        flushed pflusha
        flushed "pflush #5,#7"
        flushed "pflush #4,#4"
        flushed "pflush #0,#0,(%a0)"
        flushed "pflush #5,#7,(%a0)"
        lea     crp_v,%a1
        flushed "pmove (%a1),%crp"
        lea     srp_v,%a1
        flushed "pmove (%a1),%srp"

        step    6                        | missing and protected pages
        map     0,0
        repair  STEST,P1+1
        eq      0x11111111,T
        fault   1,T
        eqw     0x145,SSW
        eqw     0x402,PSR
        map     0,P1+5
        eq      0x11111111,T             | may be read
        repair  STEST,P1+1
        move.l  #0x33333333,T
        fault   1,T
        eqw     0x105,SSW
        eqw     0x802,PSR
        eq      0x33333333,P1
        eq      P1+0x19,STEST

        step    7                        | bus errors, translated
        escape  1f
        tst.w   NOWHERE+0x20
        bra     fail
1:      eq      1,NFAULT                 | PTESTR ignores TT0, so this looks like a
        eq      NOWHERE+0x20,VA          | missing page: the port must handle the range
        map     0,NOWHERE+1
        escape  1f
        move.w  T+4,%d0
        bra     fail
1:      fault   2,T+4
        eqw     0x165,SSW
        eqw     2,PSR
        escape  1f
        move.w  %d0,T+6
        bra     fail
1:      fault   2,T+6
        eqw     0x125,SSW
        map     0,DEV+1                  | byte write to a register
        escape  1f
        move.b  #0x55,T+4
        bra     fail
1:      fault   2,T+4
        eqw     0x1234,PLAIN
        escape  1f                       | failed table access
        tst.l   BADTAB+8
        bra     fail
1:      fault   2,BADTAB+8
        eqw     0x8402,PSR
        move.l  #WIN+2,SROOT+20          | first half of a descriptor fails once
        move.l  #P1+0x19,WIN
        move.l  #0x10203040,P1
        pflusha
        retry
        move.w  #1,ARM
        move.l  WINTAB,%d0
        fault   2,WINTAB
        eq      0x10203040,%d0
        map     0,WIN+1                  | passing error on read, then on write
        retry
        move.l  #0x44445555,WIN
        move.w  #1,ARM
        move.l  T,%d0
        fault   2,T
        eq      0x44445555,%d0
        retry
        move.w  #0x0101,ARM              | second half only
        move.l  T,%d0
        fault   2,T+2
        eq      0x44445555,%d0
        retry
        move.w  #1,ARM
        move.l  #0x66667777,T
        fault   2,T
        eq      0x66667777,WIN

        step    8                        | nothing completed is repeated
        map     0,DEV+1
        repair  STEST+4,P1+1
        clr.l   STEST+4
        pflusha
        move.w  #0,SIDES
        move.w  #0x7171,P1
        move.l  T+0xFFE,%d0              | register, then a missing page
        fault   1,T+0x1000
        eqw     1,SIDES
        eq      0x00017171,%d0
        map     1,WIN+1
        move.w  #0x7272,WIN
        retry
        move.w  #1,ARM
        move.l  T+0xFFE,%d0              | register, then a bus error
        fault   2,T+0x1000
        eqw     2,SIDES
        eq      0x00027272,%d0
        map     0,P2+1
        clr.w   P2+0xFFE
        retry
        move.w  #1,ARM
        move.w  #0x19,WATCH
        move.l  #0x81828384,T+0xFFE      | store, then a bus error
        fault   2,T+0x1000
        eqw     1,WATCH+4
        eqw     0x8182,P2+0xFFE
        eqw     0x8384,WIN
        map     0,DEV+1
        map     1,WIN+1
        retry
        move.w  #0x0101,ARM
        lea     T+0xFFC,%a0
        move.l  #0x00030000,%d2
        movem.w (%a0),%d0-%d3            | register in the middle
        fault   2,T+0x1002
        eqw     3,SIDES
        eqw     3,%d1
        eqw     0x8384,%d2

        step    9                        | instruction fetch
        move.l  #0x705C4E75,WIN          | moveq #0x5c,%d0; rts
        move.w  #0x4E75,TOP+0xFE0
        move.w  #0x60E0,TOP+0xFFE        | bra.s to the rts
        map     2,TOP+1
        map     3,NOWHERE+1
        clr.l   NFAULT
        clr.l   ACTION
        jsr     T+0x2FFE                 | prefetch past the end must be forgotten
        eq      0,NFAULT
        escape  1f
        jsr     T+0x3000
        bra     fail
1:      fault   2,T+0x3000
        eq      T+0x3000,FPC
        eqw     2,PSR
        map     3,WIN+1
        retry
        move.w  #1,ARM
        jsr     T+0x3000
        fault   2,T+0x3000
        eq      0x5C,%d0
        map     3,0
        repair  STEST+12,WIN+1
        moveq   #0,%d0
        jsr     T+0x3000
        fault   1,T+0x3000
        eqw     0x402,PSR
        eq      0x5C,%d0

        step    10                       | TAS and CAS
        map     0,P1+1
        clr.l   P1
        clr.l   ACTION
        tas     T                        | clean page
        bne     fail
        bmi     fail
        eq      0x80000000,P1
        eq      P1+0x19,STEST
        .macro  locked op         | another process takes the lock meanwhile
        map     0,P1+5
        clr.l   P1
        repair  STEST,P1+1
        move.l  #P1,POKEAT
        move.l  #0x80000000,POKEVAL
        move.w  #0x18,WATCH
        moveq   #0,%d0
        move.l  #0x12345678,%d1
        \op
        move.w  %sr,%d3
        fault   1,T
        eqw     0x802,PSR
        move.w  SSW,%d0
        andi.w  #0x1C7,%d0
        eqw     0x1C5,%d0                | data, read-modify-write, read
        .endm
        locked  "tas T"
        btst    #3,%d3                   | must see the taken lock
        beq     fail
        eq      0x80000000,P1
        locked  "cas.l %d0,%d1,T"
        btst    #2,%d3
        bne     fail
        eq      0x80000000,P1
        map     0,P1+1
        moveq   #0,%d0
        clr.l   P1
        cas.l   %d0,%d1,T
        bne     fail
        eq      0x12345678,P1
        map     1,P2+5                   | the pointer to the operand is only read
        move.l  #T,P2
        clr.l   P1
        clr.l   NFAULT
        clr.l   ACTION
        lea     T+0x1000,%a0
        cas.w   %d0,%d1,([%a0])
        bne     fail
        eq      0,NFAULT
        eq      0x56780000,P1

        move.w  #0x600D,STEP
        bra.s   .

nested: escape  fail                     | variants 1 and 7: no room for the frame
        lea     NOWHERE+0x100,%sp        | bus error
        cmpi.w  #1,%d7
        beq.s   1f
        lea     T+0x7100,%sp             | missing page
1:
        move.w  #0xAAAA,STEP
        tst.w   T+0x5000
        bra     fail

halts:  lea     T,%a0
        lea     tc_v,%a1
        lea     bad_crp,%a2
        lea     bad_tc,%a3
        move.w  #0xAAAA,STEP
        cmpi.w  #6,%d7
        beq.s   6f
        cmpi.w  #5,%d7
        beq.s   5f
        pmove   (%a1),%tc
        cmpi.w  #2,%d7
        beq.s   2f
        cmpi.w  #3,%d7
        beq.s   3f
        ptestr  #5,(%a0),#7,%a1
        bra     fail
2:      ploadw  #5,(%a0)
        bra     fail
3:      ptestr  #5,(%a0),#3
        bra     fail
5:      pmove   (%a2),%srp
        pmove   (%a1),%tc
        bra     fail
6:      pmove   (%a3),%tc
        bra     fail

| Classify as the kernel does: PTESTR separates bus errors from missing pages.
buserr: movem.l %d0-%d2/%a0-%a1,-(%sp)
        addq.l  #1,NFAULT
        move.l  22(%sp),FPC
        move.w  26(%sp),FMT
        move.w  30(%sp),%d2
        move.w  %d2,SSW
        move.l  36(%sp),%d1
        moveq   #7,%d0
        and.w   %d2,%d0
        btst    #8,%d2
        bne.s   1f
        move.l  56(%sp),%d1              | fetch: stage B address
        moveq   #1,%d0
        btst    #5,20(%sp)
        beq.s   1f
        moveq   #5,%d0
1:      move.l  %d1,VA
        movea.l %d1,%a0
        cmpi.w  #1,STEP                  | translation is off in step 1
        beq.s   act
        ptestr  %d0,(%a0),#7
        pmove   %psr,PSR
        moveq   #2,%d0
        move.w  PSR,%d1
        btst    #15,%d1
        bne.s   2f
        btst    #10,%d1
        bne.s   1f
        btst    #11,%d1
        beq.s   2f
        andi.w  #0xC0,%d2                | plain read of a protected page?
        cmpi.w  #0x40,%d2
        beq.s   2f
1:      moveq   #1,%d0
2:      move.l  %d0,TYPE
act:    move.l  ACTION,%d0
        clr.l   ACTION
        subq.l  #1,%d0
        bmi     fail
        beq.s   1f
        subq.l  #1,%d0
        beq.s   2f
        movea.l ESCSP,%sp
        movea.l ESCPC,%a0
        jmp     (%a0)
1:      movea.l FIXAT,%a0
        move.l  FIXVAL,(%a0)
        move.l  POKEAT,%d0
        beq.s   1f
        movea.l %d0,%a0
        move.l  POKEVAL,(%a0)
        clr.l   POKEAT
1:      pflusha
2:      movem.l (%sp)+,%d0-%d2/%a0-%a1
        rte

fail:   move.w  #0xBAD0,STEP
        bra.s   .

        .ifdef  KERNEL                   | NetBSD's own handler, taken from its source by
        .equ    FR_SP,60                 | check-fault.sh, ends here with type, code, address
        .equ    FR_HW,68
        .include "kernel.inc"
faultstkadj:
        move.l  (%sp),TYPE
        move.w  6(%sp),SSW
        move.l  8(%sp),VA
        move.l  82(%sp),FPC
        move.w  86(%sp),FMT
        addq.l  #1,NFAULT
        pmove   %psr,PSR
        lea     12(%sp),%sp
        movem.l (%sp),%d0-%d7/%a0-%a6
        lea     68(%sp),%sp
        movem.l %d0-%d2/%a0-%a1,-(%sp)
        bra     act
nofault: .long  0
m68k_fault_addr: .long 0
longjmp: bra    fail
        .endif

ucode:  move.l  0x8000,%d1               | runs at 10000 in user mode
        move.l  #0x77778888,0x8010
        jsr     0x11000
        trap    #0
ucode_end:
        .balign 4
srp_v:  .long   0x80000202,SROOT
crp_v:  .long   0x80000002,UROOT
bad_crp: .long  0x00050002,SROOT
tc_v:   .long   0x82C0AA00
bad_tc: .long   0x82D0A900
tt0_v:  .long   0x403F8543
