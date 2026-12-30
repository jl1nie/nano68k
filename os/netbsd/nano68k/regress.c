/*
 * User-mode checks of faults, restart, signals and FPU emulation on the nano68k kernel.
 * No libc: only system calls of NetBSD 1.6.2. Prints one line per check.
 */
typedef unsigned int u32;
typedef unsigned char u8;

#define PAGE	4096
#define SIGILL	4
#define SIGFPE	8
#define SIGBUS	10
#define SIGSEGV	11

/* The kernel only runs programs that carry the NetBSD note. */
__asm(".section .note.netbsd.ident,\"a\"; .long 7,4,1; .ascii \"NetBSD\\0\\0\"; .long 106000000");
__asm(".text; .globl _start; _start: jbsr begin");
/* System call: number and arguments as for a C function. Errors return -1. */
__asm(".globl sys; sys: movel %sp@+,%a1; movel %sp@+,%d0; movel %a1,%sp@-; trap #0;"
    "jcc 1f; moveq #-1,%d0; 1: movel %sp@+,%a1; subql #4,%sp; jmp %a1@");
extern int sys(int number, ...);
extern char start_address[] __asm("_start");

struct sigaction {
	void (*handler)(int, int, void *);
	u32 mask[4];
	int flags;
};

static int failures, checks;

static void
say(const char *s)
{
	int n;

	for (n = 0; s[n]; n++)
		;
	sys(4, 1, s, n);
}

static void
check(const char *what, int good)
{

	checks++;
	if (!good)
		failures++;
	say(good ? "ok   " : "BAD  ");
	say(what);
	say("\n");
}

/* Anonymous memory at a fixed address, or none. */
static u8 *
map(u32 at, int pages, int prot)
{

	return ((u8 *)sys(197, at, pages * PAGE, prot, 0x1012, -1, 0, 0, 0));
}

static void
unmap(u32 at, int pages)
{

	sys(73, at, pages * PAGE);
}

static int
finish(int pid)
{
	int status = -1;

	sys(7, pid, &status, 0, 0);
	return (status);
}

/* Handler that supplies the missing page and lets the instruction run again. */
static volatile int signals, lastsig;
static volatile u32 lastaddr;
static u32 repair;

static void
handler(int sig, int code, void *scp)
{

	signals++;
	lastsig = sig;
	lastaddr = code;
	if (repair)
		map(repair, 1, 3);
}

/* Handler that skips a two-byte instruction. */
static volatile int skip = 2;
struct sigcontext { int onstack, mask13; u32 sp, fp, ap, pc; int ps; u32 mask[4]; };
static void
skipper(int sig, int code, void *scp)
{

	signals++;
	lastsig = sig;
	((struct sigcontext *)scp)->pc += skip;
}

static void
catch(int sig, void (*f)(int, int, void *))
{
	struct sigaction sa;
	int i;

	sa.handler = f;
	for (i = 0; i < 4; i++)
		sa.mask[i] = 0;
	sa.flags = 0;
	sys(291, sig, &sa, 0);
	signals = 0;
}

static u8 shared[3 * PAGE] = { 1 };	/* data, so copied on write */
static u8 blank[8 * PAGE];

static void
writes(void)
{
	u8 *p = (u8 *)(((u32)shared + PAGE - 1) & ~(PAGE - 1));
	u8 *b = (u8 *)(((u32)blank + PAGE - 1) & ~(PAGE - 1));
	int pid, r, i;
	u32 old, x[4];

	/* The first write to a shared page is a TAS, then a CAS. */
	p[5] = 0x12;
	*(u32 *)(p + 8) = 77;
	if ((pid = sys(2)) == 0) {
		__asm __volatile("clrl %0; tas %1; smi %0" : "=&d"(r) : "m"(p[5]) : "cc");
		if (r != 0 || p[5] != 0x92)
			sys(1, 1);
		old = 77;
		__asm __volatile("casl %0,%2,%1" : "+d"(old), "+m"(*(u32 *)(p + 8)) : "d"(99) : "cc");
		sys(1, old != 77 || *(u32 *)(p + 8) != 99 ? 2 : 0);
	}
	r = finish(pid);
	check("TAS and CAS on a copy-on-write page", r == 0 && p[5] == 0x12 && *(u32 *)(p + 8) == 77);
	if ((pid = sys(2)) == 0) {
		old = 77;
		__asm __volatile("casl %0,%2,%1" : "+d"(old), "+m"(*(u32 *)(p + 8)) : "d"(99) : "cc");
		sys(1, old != 77 || *(u32 *)(p + 8) != 99 ? 2 : 0);
	}
	check("CAS as the first write", finish(pid) == 0 && *(u32 *)(p + 8) == 77);

	*(u32 *)(b + PAGE - 2) = 0x12345678;
	check("long store across two new pages", *(unsigned short *)(b + PAGE - 2) == 0x1234 &&
	    *(unsigned short *)(b + PAGE) == 0x5678);
	__asm __volatile("movel #0x11111111,%%d0; movel #0x22222222,%%d1; movel #0x33333333,%%d2;"
	    "movel #0x44444444,%%d3; moveml %%d0-%%d3,%0" : "=m"(*(u32 *)(b + 3 * PAGE - 6)) : :
	    "d0", "d1", "d2", "d3");
	for (r = 1, i = 0; i < 16; i++)
		r &= b[3 * PAGE - 6 + i] == 0x11 * (i / 4 + 1);
	check("MOVEM store across two new pages", r);
	__asm __volatile("moveal %1,%%a0; moveml %%a0@,%%d0-%%d2/%%a0; moveml %%d0-%%d2/%%a0,%0"
	    : "=m"(x[0]) : "g"(b + 5 * PAGE - 8) : "a0", "d0", "d1", "d2", "memory");
	check("MOVEM load of its own base register", (x[0] | x[1] | x[2] | x[3]) == 0);
	__asm __volatile("moveal %0,%%a0; movel #7,%%a0@-; movel #8,%%a0@-" : : "g"(b + 7 * PAGE + 4) : "a0", "memory");
	check("predecrement across a page boundary", *(u32 *)(b + 7 * PAGE) == 7 && *(u32 *)(b + 7 * PAGE - 4) == 8);
}

#define HOLE	0x20000000

static void
faults(void)
{
	volatile u32 *w = (u32 *)HOLE;
	u32 v;
	int r;

	catch(SIGSEGV, handler);
	catch(SIGBUS, handler);
	unmap(HOLE, 2);
	repair = HOLE;
	v = w[3];
	check("load restarts after a signal handler", v == 0 && signals == 1 && lastsig == SIGSEGV &&
	    (lastaddr & ~(PAGE - 1)) == HOLE);
	unmap(HOLE, 1);
	w[4] = 0xabcd1234;
	check("store restarts after a signal handler", w[4] == 0xabcd1234 && signals == 2);
	unmap(HOLE, 1);
	__asm __volatile("clrl %0; tas %1; smi %0" : "=&d"(r) : "m"(*(u8 *)(HOLE + 9)) : "cc");
	check("TAS restarts after a signal handler", r == 0 && *(u8 *)(HOLE + 9) == 0x80 && signals == 3);
	map(HOLE, 1, 3);
	unmap(HOLE + PAGE, 1);
	repair = HOLE + PAGE;
	*(u32 *)(HOLE + PAGE - 2) = 0x55667788;
	check("half a store restarts after a signal handler", *(u32 *)(HOLE + PAGE - 2) == 0x55667788 && signals == 4);
	map(HOLE, 1, 1);
	repair = 0;
	catch(SIGSEGV, skipper);
	catch(SIGBUS, skipper);
	__asm __volatile("moveal %0,%%a0; moveq #1,%%d0; movel %%d0,%%a0@" : : "g"(HOLE) : "a0", "d0", "memory");
	check("write to a read-only page is refused", signals == 1 && w[0] == 0);
	__asm __volatile("moveal %0,%%a0; moveq #1,%%d0; movel %%d0,%%a0@" : : "g"(start_address) : "a0", "d0", "memory");
	check("write to program text is refused", signals == 2);
	__asm __volatile("moveal %0,%%a0; movel %%a0@,%%d0" : : "g"(0x40000000) : "a0", "d0");
	check("device registers are out of reach", signals == 3);
	catch(SIGILL, skipper);
	skip = 4;
	__asm __volatile("movew #0x2700,%%sr" : : : "cc");
	check("privileged instruction is refused", signals == 1 && lastsig == SIGILL);
	skip = 2;
	__asm __volatile(".word 0x4afc");
	check("illegal instruction is reported", signals == 2);
	catch(SIGFPE, skipper);
	skip = 0;
	__asm __volatile("moveq #1,%%d0; moveq #0,%%d1; divul %%d1,%%d0" : : : "d0", "d1");
	check("division by zero is reported", signals == 1 && lastsig == SIGFPE);
}

/* Bits of a double. */
static int
same(double *d, u32 high, u32 low)
{

	return (((u32 *)d)[0] == high && ((u32 *)d)[1] == low);
}

static void
floats(void)
{
	double r[4];
	int i, k, n, pid[3], good = 1;

	__asm __volatile("fmoveb #2,%%fp0; fsqrtx %%fp0; fmoved %%fp0,%0" : "=m"(r[0]) : : "fp0");
	__asm __volatile("fmoveb #1,%%fp0; fdivb #3,%%fp0; fmoved %%fp0,%0" : "=m"(r[1]) : : "fp0");
	__asm __volatile("fmoveb #1,%%fp0; fatanx %%fp0; fmulb #4,%%fp0; fmoved %%fp0,%0" : "=m"(r[2]) : : "fp0");
	check("square root of 2", same(&r[0], 0x3ff6a09e, 0x667f3bcd));
	check("one third", same(&r[1], 0x3fd55555, 0x55555555));
	check("pi", same(&r[2], 0x400921fb, 0x54442d18));
	n = 0;
	__asm __volatile("fmoveb #1,%%fp1; fcmpb #2,%%fp1; fblt 1f; moveq #9,%0; 1: fmovemx %%fp1,%%sp@-; fmoveb #5,%%fp1;"
	    "fmovemx %%sp@+,%%fp1" : "+d"(n) : : "fp1", "cc", "memory");
	check("compare and branch", n == 0);

	/* Three processes share the CPU; each keeps its own registers. */
	for (k = 0; k < 3; k++)
		if ((pid[k] = sys(2)) == 0) {
			__asm __volatile("fmovel %0,%%fp2" : : "d"(k + 1) : "fp2");
			for (i = 0; i < 300; i++) {
				__asm __volatile("faddl %0,%%fp2" : : "d"(k + 1) : "fp2");
				for (n = 0; n < 100; n++)
					__asm __volatile("nop");
			}
			__asm __volatile("fmovel %%fp2,%0" : "=d"(n));
			sys(1, n != 301 * (k + 1));
		}
	for (k = 0; k < 3; k++)
		good &= finish(pid[k]) == 0;
	check("FPU registers of three processes", good);
}

void
begin(void)
{

	writes();
	faults();
	floats();
	say(failures ? "REGRESS FAILED\n" : "REGRESS PASSED\n");
	sys(1, failures != 0);
}
