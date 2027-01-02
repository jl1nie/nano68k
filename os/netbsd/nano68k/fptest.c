/*
 * Floating point of a 68881 on a 68040: what the CPU leaves to the FPSP, run as a user program on kernel N138.
 * No libc: only system calls of NetBSD 1.6.2. `fptest [quick] [-v] [table] [sigfpe] [procs] [paged]`: without a section
 * name all four run, in this order (paged last: it can stop the machine); quick only shortens the run with four processes; -v prints each case of the table
 * before it runs. The last line is FPTEST PASSED or FPTEST FAILED.
 *
 * Specification. Each case is one FP instruction, run with every other register holding a known value:
 *   - FMOVECR (the 22 defined constants), FINT and FINTRZ in the four rounding modes, every transcendental function,
 *     FSINCOS, FMOD, FREM, FSCALE, FGETEXP, FGETMAN, packed decimal in and out (static and dynamic k-factor);
 *   - operands from a register, from memory as b, w, l, s, d, x and p, from a data register, immediate, and through
 *     (An)+, -(An), d16(An), (d8,An,Xn), absolute and PC-relative addresses;
 *   - denormals and unnormals in s, d and x for the instructions the FPU does itself; NaN, infinity, zero;
 *     overflow and underflow, of the software functions and of the hardware's arithmetic.
 * Checked for each: the result (exact, or within Motorola's stated error bound of the function, in units of the last
 * place), FPSR (condition codes, quotient, exception and accrued bytes), FPIAR, FPCR, the other seven FP registers,
 * D0-D7, A0-A6 with the one change an addressing mode makes, SP, CCR and the memory around the operand.
 * Then: SIGFPE for an enabled exception and going on after it; four processes with different FP contexts, one packed
 * operand of each still on the disk; operands on pages the process does not have yet (restart, copyin, copyout).
 * Not covered: FSAVE frames seen directly (supervisor only), FP in a signal handler, a bad user address in a packed
 * move (the FPSP ignores the error of copyin and copyout).
 *
 * Expected values: fptest-gen.py, not from the FPSP or an emulator.
 */
#include "user.h"

typedef unsigned short u16;

#define HAS3	1	/* fp3 gets e3 */
#define HAS4	2	/* fp4 gets e4 */
#define SKIP1	4	/* fp1 is written too */
#define INDEXED	8	/* (8,a0,d1.l) */
#define HASD2	16
#define ED2	32	/* d2 gets ed2 */
#define HASD3	64
#define OUT	128	/* the operand is a result */

struct fpcase {
	const char *group, *name;
	void (*code)(void);
	int flags;
	u32 src[3];
	int srclen, a0, da0;
	u32 fp1[3], fp3[3], fp4[3], e3[3], e4[3];
	int tol;
	u32 fpcr, fpsr, mask, d2, ed2, d3;
	u32 out[3];
	int outlen;
};

/* Registers before and after; the offsets are used by run(). */
struct regs {
	u32 fp[8][3];		/* 0 */
	u32 fpcr, fpsr, fpiar;	/* 96 */
	u32 d[8], a[7];		/* 108, 140 */
	u32 sp;			/* 168 */
	u32 ccr;		/* 172 */
};
struct regs rin __asm("rin"), rout __asm("rout");
u32 saved_sp __asm("saved_sp");
u32 buffer[128] __asm("fptest_buffer");
volatile int trapped __asm("trapped");

extern void run(void (*code)(void)) __asm("run");
extern char recover[] __asm("recover");

__asm(".text; .even; .globl run; run: movel %sp@(4),%a0; moveml %d2-%d7/%a2-%a6,%sp@-; movel %sp,saved_sp;"
    "pea 1f; movel %a0,%sp@-;"
    "fmovemx rin,%fp0-%fp7; fmovel rin+96,%fpcr; fmovel rin+100,%fpsr; fmovel rin+104,%fpiar;"
    "movew rin+174,%ccr; moveml rin+108,%d0-%d7/%a0-%a6; rts;"
    "1: movew %ccr,rout+174; moveml %d0-%d7/%a0-%a6,rout+108; movel %sp,rout+168;"
    "fmovel %fpcr,rout+96; fmovel %fpsr,rout+100; fmovel %fpiar,rout+104; fmovemx %fp0-%fp7,rout;"
    ".globl recover; recover: movel saved_sp,%sp; fmovel #0,%fpcr; moveml %sp@+,%d2-%d7/%a2-%a6; rts");

#include "fptest-tab.h"

#define CASES	((int)(sizeof(table) / sizeof(table[0])))

static int verbose;

static int
streq(const char *a, const char *b)
{

	while (*a && *a == *b)
		a++, b++;
	return (*a == *b);
}

static void
hex(u32 v)
{
	char s[9];
	int i;

	for (i = 0; i < 8; i++)
		s[i] = "0123456789abcdef"[v >> (28 - 4 * i) & 15];
	s[8] = 0;
	say(s);
}

static void
dec(u32 n)
{
	char s[12];
	int i = 11;

	s[i] = 0;
	do
		s[--i] = '0' + n % 10;
	while (n /= 10);
	say(&s[i]);
}

static void
ext(const u32 *v)
{

	hex(v[0]);
	say(".");
	hex(v[1]);
	hex(v[2]);
}

static int signals, lastsig;
struct sigcontext { int onstack, mask13; u32 sp, fp, ap, pc; int ps; u32 mask[4]; };

/* A case that ends in a signal goes on behind the instruction. */
static void
crashed(int sig, int code, void *scp)
{

	trapped = sig;
	((struct sigcontext *)scp)->pc = (u32)recover;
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
}

static void
guards(void)
{

	catch(SIGILL, crashed);
	catch(SIGFPE, crashed);
	catch(SIGBUS, crashed);
	catch(SIGSEGV, crashed);
}

/* Extended numbers: is got the expected value, within tol units of the last place? */
static int
isnan_(const u32 *v)
{

	return ((v[0] & 0x7fff0000) == 0x7fff0000 && ((v[1] & 0x7fffffff) | v[2]) != 0);
}

static int
close_enough(const u32 *got, const u32 *want, int tol)
{
	u32 g[3], w[3], eg, ew, lo, mid, hi;
	int borrow, i;

	if (isnan_(want))
		return (isnan_(got) && (got[1] & 0x40000000) != 0);
	eg = got[0] >> 16 & 0x7fff;
	ew = want[0] >> 16 & 0x7fff;
	if ((got[0] ^ want[0]) >> 31)
		return (0);
	if (ew == 0x7fff)
		return (eg == 0x7fff && ((got[1] & 0x7fffffff) | got[2]) == 0);
	if ((want[1] | want[2]) == 0)
		return (eg == 0 && (got[1] | got[2]) == 0);
	if (eg != 0 && !(got[1] & 0x80000000))
		return (0);	/* not normalized */
	/* exponent * 2^63 + mantissa, as three words, counts the numbers in order */
	for (i = 0; i < 2; i++) {
		const u32 *v = i ? want : got;
		u32 *k = i ? w : g, e = i ? ew : eg;

		k[2] = v[2];
		k[1] = v[1] + (e << 31);
		k[0] = (e >> 1) + (k[1] < v[1]);
	}
	if (g[0] < w[0] || (g[0] == w[0] && (g[1] < w[1] || (g[1] == w[1] && g[2] < w[2])))) {
		for (i = 0; i < 3; i++) {
			lo = g[i]; g[i] = w[i]; w[i] = lo;
		}
	}
	borrow = g[2] < w[2];
	lo = g[2] - w[2];
	mid = g[1] - w[1] - borrow;
	borrow = g[1] < w[1] || (g[1] == w[1] && borrow);
	hi = g[0] - w[0] - borrow;
	return (hi == 0 && mid == 0 && lo <= (u32)tol);
}

static int
same3(const u32 *a, const u32 *b)
{

	return (a[0] == b[0] && a[1] == b[1] && a[2] == b[2]);
}

static void
copy3(u32 *to, const u32 *from)
{

	to[0] = from[0];
	to[1] = from[1];
	to[2] = from[2];
}

static const u32 FILL[8][3] = {
	{ 0x40010000, 0xa0000000, 0x00000000 }, { 0 }, { 0xc0020000, 0xb0000000, 0x00000001 }, { 0 }, { 0 },
	{ 0x3ffb0000, 0xcccccccc, 0xcccccccd }, { 0x7fff0000, 0x00000000, 0x00000000 }, { 0xbfff0000, 0xffffffff, 0xfffffffe },
};

static int fpiar_wrong;
static char fpiar_first[80];

static void
report(const struct fpcase *c, const char *what, int *bad)
{

	if (!(*bad)++) {
		say("BAD  ");
		say(c->group);
		say(": ");
		say(c->name);
		say(":");
	}
	say(" ");
	say(what);
}

static void
report3(const struct fpcase *c, const char *what, int *bad, const u32 *got, const u32 *want)
{

	report(c, what, bad);
	say(" ");
	ext(got);
	say(" want ");
	ext(want);
}

static void
report1(const struct fpcase *c, const char *what, int *bad, u32 got, u32 want)
{

	report(c, what, bad);
	say(" ");
	hex(got);
	say(" want ");
	hex(want);
}

/* Run one case with the operand at op; the 64 bytes on each side of it are checked too. Returns the faults. */
static int
one(const struct fpcase *c, u8 *op)
{
	static const char *reg[] = { "fp0", "fp1", "fp2", "fp3", "fp4", "fp5", "fp6", "fp7" };
	static u8 image[64 + 12 + 64];
	const u8 *bytes;
	u32 want;
	int i, bad = 0;

	if (verbose) {
		say("run  ");
		say(c->name);
		say("\n");
	}
	for (i = 0; i < (int)sizeof(image); i++)
		image[i] = 0xee;
	bytes = (const u8 *)c->src;
	for (i = 0; i < c->srclen; i++)
		image[64 + i] = bytes[i];
	for (i = 0; i < (int)sizeof(image); i++)
		op[i - 64] = image[i];
	for (i = 0; i < 8; i++)
		copy3(rin.fp[i], FILL[i]);
	copy3(rin.fp[1], c->fp1);
	copy3(rin.fp[3], c->fp3);
	copy3(rin.fp[4], c->fp4);
	rin.fpcr = c->fpcr;
	rin.fpsr = 0x0f5aff88;
	rin.fpiar = 0x13579bdf;
	for (i = 0; i < 8; i++)
		rin.d[i] = 0x11111111u * i ^ 0x80402010;
	for (i = 0; i < 7; i++)
		rin.a[i] = 0x0a0a0000 + 0x1234 * i;
	rin.a[0] = (u32)op + c->a0;
	if (c->flags & INDEXED) {
		rin.a[0] = (u32)op - 24;
		rin.d[1] = 16;
	}
	if (c->flags & HASD2)
		rin.d[2] = c->d2;
	if (c->flags & ED2)
		rin.d[2] = 0x12345678;
	if (c->flags & HASD3)
		rin.d[3] = c->d3;
	rin.ccr = 0x15;
	for (i = 0; i < (int)(sizeof(rin) / 4); i++)
		((u32 *)&rout)[i] = ((u32 *)&rin)[i];
	rout.fpsr = 0;
	trapped = 0;
	run(c->code);

	if (trapped) {
		report1(c, "signal", &bad, trapped, 0);
		say("\n");
		return (bad);
	}
	if ((c->flags & HAS3) ? !close_enough(rout.fp[3], c->e3, c->tol) : !same3(rout.fp[3], rin.fp[3]))
		report3(c, "fp3", &bad, rout.fp[3], c->flags & HAS3 ? c->e3 : rin.fp[3]);
	if ((c->flags & HAS4) ? !close_enough(rout.fp[4], c->e4, c->tol) : !same3(rout.fp[4], rin.fp[4]))
		report3(c, "fp4", &bad, rout.fp[4], c->flags & HAS4 ? c->e4 : rin.fp[4]);
	for (i = 0; i < 8; i++)
		if (i != 3 && i != 4 && !(i == 1 && (c->flags & SKIP1)) && !same3(rout.fp[i], rin.fp[i]))
			report3(c, reg[i], &bad, rout.fp[i], rin.fp[i]);
	if ((rout.fpsr ^ c->fpsr) & c->mask)
		report1(c, "fpsr", &bad, rout.fpsr, c->fpsr);
	if (rout.fpcr != rin.fpcr)
		report1(c, "fpcr", &bad, rout.fpcr, rin.fpcr);
	if (rout.fpiar != (u32)c->code && !fpiar_wrong++) {
		for (i = 0; i < 79 && c->name[i]; i++)
			fpiar_first[i] = c->name[i];
	}
	for (i = 0; i < 8; i++) {
		want = i == 2 && (c->flags & ED2) ? c->ed2 : rin.d[i];
		if (rout.d[i] != want)
			report1(c, i == 2 ? "d2" : "d-register", &bad, rout.d[i], want);
	}
	for (i = 0; i < 7; i++) {
		want = rin.a[i] + (i ? 0 : c->da0);
		if (rout.a[i] != want)
			report1(c, i ? "a-register" : "a0", &bad, rout.a[i], want);
	}
	if (rout.sp != saved_sp)
		report1(c, "sp", &bad, rout.sp, saved_sp);
	if ((rout.ccr & 0x1f) != 0x15)
		report1(c, "ccr", &bad, rout.ccr & 0x1f, 0x15);
	if (c->flags & OUT) {
		bytes = (const u8 *)c->out;
		for (i = 0; i < c->outlen; i++)
			image[64 + i] = bytes[i];
		for (i = 0; i < c->outlen && op[i] == bytes[i]; i++)
			;
		if (i < c->outlen) {
			report(c, "stored", &bad);
			say(" ");
			for (i = 0; i < 3; i++)
				hex(((u32 *)op)[i]);
			say(" want ");
			for (i = 0; i < 3; i++)
				hex(c->out[i]);
		}
	}
	for (i = 0; i < (int)sizeof(image); i++)
		if (op[i - 64] != image[i] && !((c->flags & OUT) && i >= 64 && i < 64 + c->outlen)) {
			report1(c, "memory at offset", &bad, i - 64, image[i]);
			break;
		}
	if (bad)
		say("\n");
	return (bad);
}

static void
tally(const char *what, int n, int bad)
{

	checks += n;
	failures += bad;
	say(bad ? "BAD  " : "ok   ");
	say(what);
	say(": ");
	if (bad) {
		dec(bad);
		say(" of ");
	}
	dec(n);
	say("\n");
}

static void
all_cases(void)
{
	u8 *op = (u8 *)buffer + 64;
	int i, n = 0, bad = 0;

	for (i = 0; i < CASES; i++) {
		n++;
		bad += one(&table[i], op) != 0;
		if (i + 1 == CASES || !streq(table[i].group, table[i + 1].group)) {
			tally(table[i].group, n, bad);
			n = bad = 0;
		}
	}
	if (fpiar_wrong) {
		say("BAD  FPIAR is not the instruction's address in ");
		dec(fpiar_wrong);
		say(" cases, first: ");
		say(fpiar_first);
		say("\n");
	}
	checks++;
	failures += fpiar_wrong != 0;
	if (!fpiar_wrong)
		say("ok   FPIAR holds the instruction's address\n");
}

#define HOLE	0x20000000

static u32
usage(int field)
{
	u32 r[18];

	sys(117, 0, r);
	return (r[field]);
}
#define MAJFLT	9
#define NIVCSW	17

/* The operand lies across a page boundary on two pages that the child has not touched. */
static void
paged_cases(void)
{
	int i, pid, status, bad = 0, n = (int)(sizeof(paged) / sizeof(paged[0]));
	const struct fpcase *c;
	u8 *op, *p;
	int k;

	map(HOLE, 4 * n, 3);
	for (i = 0; i < n; i++) {
		c = &table[paged[i]];
		op = (u8 *)(HOLE + (4 * i + 2) * PAGE - 4);
		say("     absent page: ");
		say(c->name);
		say("\n");
		/* The parent fills the pages; the child's map starts empty, so its first access faults. */
		for (p = op - 64; p < op + 76; p++)
			*p = 0xee;
		for (k = 0; k < c->srclen; k++)
			op[k] = ((const u8 *)c->src)[k];
		if ((pid = sys(2)) == 0) {
			/* one() writes the operand again: run a copy of it that does not. */
			static u8 image[12];
			int j, faults = 0;

			for (j = 0; j < 8; j++)
				copy3(rin.fp[j], FILL[j]);
			copy3(rin.fp[1], c->fp1);
			copy3(rin.fp[3], c->fp3);
			copy3(rin.fp[4], c->fp4);
			rin.fpcr = c->fpcr;
			rin.fpsr = 0x0f5aff88;
			for (j = 0; j < 7; j++)
				rin.a[j] = 0x0a0a0000 + 0x1234 * j;
			rin.a[0] = (u32)op + c->a0;
			if (c->flags & INDEXED) {
				rin.a[0] = (u32)op - 24;
				rin.d[1] = 16;
			}
			trapped = 0;
			run(c->code);
			faults += trapped != 0;
			faults += rout.a[0] != rin.a[0] + c->da0;
			if (c->flags & HAS3)
				faults += !close_enough(rout.fp[3], c->e3, c->tol);
			if (c->flags & HAS4)
				faults += !close_enough(rout.fp[4], c->e4, c->tol);
			faults += ((rout.fpsr ^ c->fpsr) & c->mask) != 0;
			for (j = 0; j < (c->flags & OUT ? c->outlen : c->srclen); j++)
				image[j] = ((const u8 *)(c->flags & OUT ? c->out : c->src))[j];
			for (j = 0; j < (c->flags & OUT ? c->outlen : c->srclen); j++)
				faults += op[j] != image[j];
			faults += op[-1] != 0xee || op[c->flags & OUT ? c->outlen : c->srclen] != 0xee;
			sys(1, faults != 0);
		}
		status = finish(pid);
		if (status != 0) {
			bad++;
			say("BAD  absent page: ");
			say(c->name);
			say(": status ");
			hex(status);
			say("\n");
		}
	}
	tally("operands on absent pages", n, bad);
}

/*
 * Four processes. Each loads fp2-fp7 and the rounding mode once with values of its own, then computes from them again
 * and again through the FPSP and compares with its first time round. In the middle it reads a packed number from a page
 * of the program file that nobody has read, so that the FPSP's copyin may sleep while the others compute.
 */
u32 kept[7][3] __asm("kept");		/* what fp2-fp7 must still be */
u32 results[4][3] __asm("results");
u8 packbuf[12] __asm("packbuf");

__asm(".text; .even; .globl load_context; load_context: fmovemx kept,%fp2-%fp7; movel %sp@(4),%d0;"
    "fmovel %d0,%fpcr; rts;"
    ".globl one_round; one_round: fsinx %fp2,%fp0; fmovemx %fp0,results; fetoxx %fp3,%fp0;"
    "fintrzx %fp4,%fp1; faddx %fp1,%fp0; fmovemx %fp0,results+12; fmovecrx #0x32,%fp1; flognx %fp5,%fp0;"
    "faddx %fp1,%fp0; fmovemx %fp0,results+24; fmovep %fp6,packbuf{#17}; fmovep packbuf,%fp0;"
    "fmovemx %fp0,results+36; rts;"
    ".globl from_disk; from_disk: movel %sp@(4),%a0; fmovep %a0@,%fp0; fmovemx %fp0,results; rts;"
    ".globl read_context; read_context: movel %sp@(4),%a0; fmovemx %fp2-%fp7,%a0@; fmovel %fpcr,%d0; rts");
extern void load_context(u32 fpcr), one_round(void), from_disk(const u32 *);
extern u32 read_context(u32 *);

static void
processes(int quick)
{
	static u32 first[4][3], now[6][3];
	const u32 *disk[4] = { fromdisk0, fromdisk1, fromdisk2, fromdisk3 };
	int pid[4], k, i, j, faults, status, bad = 0, switches = quick ? 3 : 20, most = quick ? 600 : 6000;
	u32 major, minimum = quick ? 10 : 100;

	for (k = 0; k < 4; k++)
		if ((pid[k] = sys(2)) == 0) {
			u32 mode = k << 4, start = usage(NIVCSW);

			for (i = 0; i < 6; i++) {
				kept[i][0] = 0x3fff0000 + ((i + k) % 3 << 16);
				kept[i][1] = 0x90000000 + k * 0x01234567 + i * 0x00100000;
				kept[i][2] = 0x12345678 * (k + 1) + i;
			}
			load_context(mode);
			one_round();
			for (j = 0; j < 4; j++)
				copy3(first[j], results[j]);
			major = usage(MAJFLT);
			faults = 0;
			for (i = 0; i < most && (i < (int)minimum || usage(NIVCSW) - start < switches); i++) {
				if (i == 2) {
					from_disk(disk[k]);
					faults += !same3(results[0], fromdisk_value[k]);
					major = usage(MAJFLT) - major;
				}
				one_round();
				for (j = 0; j < 4; j++)
					faults += !same3(results[j], first[j]);
			}
			faults += read_context(now[0]) != mode;
			for (j = 0; j < 6; j++)
				faults += !same3(now[j], kept[j]);
			say("     process ");
			dec(k);
			say(": rounds ");
			dec(i);
			say(", preempted ");
			dec(usage(NIVCSW) - start);
			say(" times, major faults for the operand ");
			dec(major);
			say(faults ? ", wrong results " : "");
			if (faults)
				dec(faults);
			say("\n");
			sys(1, faults != 0 || usage(NIVCSW) - start < 1);
		}
	for (k = 0; k < 4; k++) {
		status = finish(pid[k]);
		bad += status != 0;
	}
	tally("processes with their own FP contexts", 4, bad);
}

/* SIGFPE: the exception is enabled, the instruction runs, the program goes on after the handler. */
static void
counted(int sig, int code, void *scp)
{

	signals++;
	lastsig = sig;
	if (signals > 3)
		sys(1, 99);	/* the exception does not go away */
}

#define FPE(name, body) \
static void name(u32 *a, u32 *b, u32 *r, u32 enable) \
{ __asm __volatile("fmovemx %1@,%%fp0; fmovemx %0@,%%fp3; fmovel #0,%%fpsr; fmovel %3,%%fpcr; " body \
    "; fnop; fmovel #0,%%fpcr; fmovemx %%fp3,%2@" : : "a"(a), "a"(b), "a"(r), "d"(enable) : "fp0", "fp3", "memory"); }
FPE(e_logn, "flognx %%fp0,%%fp3")
FPE(e_sin, "fsinx %%fp0,%%fp3")
FPE(e_etox, "fetoxx %%fp0,%%fp3")
FPE(e_mod, "fmodx %%fp0,%%fp3")
FPE(e_add, "faddx %%fp0,%%fp3")
FPE(e_div, "fdivx %%fp0,%%fp3")
FPE(e_mul, "fmulx %%fp0,%%fp3")
FPE(e_bsun, "ftstx %%fp0; fjgt 1f; 1:")

static const struct fpe {
	const char *name;
	void (*f)(u32 *, u32 *, u32 *, u32);
	u32 dst[3], src[3], enable, exc;
	int keeps;		/* the destination keeps its value */
} fpe[] = {
	{ "divide by zero, flogn(0)", e_logn, { 0x40010000, 0xe0000000, 0 }, { 0, 0, 0 }, 0x400, 0x400, 1 },
	{ "divide by zero, fdiv", e_div, { 0x40010000, 0xe0000000, 0 }, { 0, 0, 0 }, 0x400, 0x400, 1 },
	{ "operand error, fsin(inf)", e_sin, { 0x40010000, 0xe0000000, 0 }, { 0x7fff0000, 0, 0 }, 0x2000, 0x2000, 1 },
	{ "operand error, fmod by 0", e_mod, { 0x40010000, 0xe0000000, 0 }, { 0, 0, 0 }, 0x2000, 0x2000, 1 },
	{ "signalling NaN, fadd", e_add, { 0x40010000, 0xe0000000, 0 }, { 0x7fff0000, 0x80000000, 1 }, 0x4000, 0x4000, 1 },
	{ "overflow, fetox(2^15)", e_etox, { 0x40010000, 0xe0000000, 0 }, { 0x400e0000, 0x80000000, 0 }, 0x1000, 0x1000, 0 },
	{ "overflow, fmul", e_mul, { 0x7ffe0000, 0x80000000, 0 }, { 0x40010000, 0x80000000, 0 }, 0x1000, 0x1000, 0 },
	{ "underflow, fetox(-2^15)", e_etox, { 0x40010000, 0xe0000000, 0 }, { 0xc00e0000, 0x80000000, 0 }, 0x800, 0x800, 0 },
	{ "underflow, fmul", e_mul, { 0x00010000, 0x80000000, 0 }, { 0x00010000, 0x80000000, 0 }, 0x800, 0x800, 0 },
	{ "inexact, fsin(1)", e_sin, { 0x40010000, 0xe0000000, 0 }, { 0x3fff0000, 0x80000000, 0 }, 0x200, 0x200, 0 },
	{ "branch on unordered", e_bsun, { 0x40010000, 0xe0000000, 0 }, { 0x7fff0000, 0xffffffff, 0xffffffff }, 0x8000, 0x8000, 1 },
};

static void
sigfpe(void)
{
	static const u32 half[3] = { 0x3ffe0000, 0x80000000, 0 }, two[3] = { 0x40000000, 0x80000000, 0 };
	/* sin(0.5) to one unit of the last place */
	static const u32 sinhalf[3] = { 0x3ffd0000, 0xf57743a2, 0x582f7f43 };
	int i, pid, status, faults, bad = 0, n = (int)(sizeof(fpe) / sizeof(fpe[0]));
	u32 a[3], b[3], r[3], sr;

	for (i = 0; i < n; i++) {
		if ((pid = sys(2)) == 0) {
			copy3(a, fpe[i].dst);
			copy3(b, fpe[i].src);
			signals = 0;
			catch(SIGFPE, counted);
			fpe[i].f(a, b, r, fpe[i].enable);
			__asm __volatile("fmovel %%fpsr,%0" : "=d"(sr));
			faults = 0;
			if (signals != 1 || lastsig != SIGFPE)
				faults |= 1;
			if (!(sr & fpe[i].exc))
				faults |= 2;
			if (fpe[i].keeps && !same3(r, a))
				faults |= 4;
			/* the FPU and the FPSP still work */
			copy3(b, half);
			copy3(a, two);
			e_sin(a, b, r, 0);
			if (!close_enough(r, sinhalf, 1))
				faults |= 8;
			if (faults) {
				say("     signals ");
				dec(signals);
				say(", fpsr ");
				hex(sr);
				say("\n");
			}
			sys(1, faults);
		}
		status = finish(pid);
		if (status != 0) {
			bad++;
			say("BAD  SIGFPE: ");
			say(fpe[i].name);
			say(": status ");
			hex(status);
			say(" (exit code: 1 signal count, 2 FPSR, 4 destination, 8 afterwards)\n");
		}
	}
	tally("SIGFPE and going on", n, bad);
}

void
begin(int argc, char *argv0)
{
	static const char *section[4] = { "table", "sigfpe", "procs", "paged" };
	char **argv = &argv0;
	int i, k, quick = 0, chosen = 0;

	for (i = 1; i < argc; i++) {
		quick |= streq(argv[i], "quick");
		verbose |= streq(argv[i], "-v");
		for (k = 0; k < 4; k++)
			chosen |= streq(argv[i], section[k]) << k;
	}
	if (!chosen)
		chosen = 15;
	guards();
	if (chosen & 1)
		all_cases();
	if (chosen & 2)
		sigfpe();
	if (chosen & 4)
		processes(quick);
	if (chosen & 8)
		paged_cases();
	say("checks ");
	dec(checks);
	say(", bad ");
	dec(failures);
	say(failures ? "\nFPTEST FAILED\n" : "\nFPTEST PASSED\n");
	sys(1, failures != 0);
}
