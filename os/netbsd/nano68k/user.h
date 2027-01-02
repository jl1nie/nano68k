/*
 * What the user-mode test programs share. No libc: only system calls of NetBSD 1.6.2.
 * The program defines begin().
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

static int
finish(int pid)
{
	int status = -1;

	sys(7, pid, &status, 0, 0);
	return (status);
}
