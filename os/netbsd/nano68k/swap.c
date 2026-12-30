/*
 * Swap check for the nano68k kernel: more memory than is free, every word checked. Prints the
 * pages swapped. Needs about 9 MiB of swap.
 */
#include "user.h"

#define PAGES	1664		/* 6.5 MiB */
#define WORDS	(PAGE / 4)
#define BASE	((u32 *)0x20000000)

static u8 changed[PAGES];

static u32
pattern(int page, int word, int generation)
{

	return ((page * 0x9e3779b1u + word * 0x01000193u) ^ generation * 0x5bd1e995u);
}

static void
fill(int page, int generation)
{
	u32 *p = BASE + page * WORDS;
	u32 v = pattern(page, 0, 0), g = generation * 0x5bd1e995u;
	int i;

	for (i = 0; i < WORDS; i++, v += 0x01000193u)
		*p++ = v ^ g;
	changed[page] = generation;
}

/* 1 if the page holds exactly what was written last. */
static int
intact(int page)
{
	u32 *p = BASE + page * WORDS;
	u32 v = pattern(page, 0, 0), g = changed[page] * 0x5bd1e995u, bad = 0;
	int i;

	for (i = 0; i < WORDS; i++, v += 0x01000193u)
		bad |= *p++ ^ v ^ g;
	return (bad == 0);
}

/* A counter of struct uvmexp_sysctl, all 64-bit values. */
static u32 counters[256];
static u32
counter(int n)
{
	int name[2] = { 2, 5 }, len = sizeof(counters);

	sys(202, name, 2, counters, &len, 0, 0);
	return (counters[2 * n + 1]);
}
#define FREE	4
#define SWAPIN	20		/* nswget: 1.6.2 never counts pgswapin */
#define SWAPOUT	34

static void
number(const char *what, u32 n)
{
	char s[12];
	int i = 11;

	s[i] = 0;
	do
		s[--i] = '0' + n % 10;
	while (n /= 10);
	say(what);
	say(&s[i]);
	say("\n");
}

void
begin(void)
{
	int i, good, pid;
	u32 in = counter(SWAPIN), out = counter(SWAPOUT);

	number("free pages before: ", counter(FREE));
	map((u32)BASE, PAGES, 3);
	for (i = 0; i < PAGES; i++)
		fill(i, 1);
	say("filled\n");
	for (good = 1, i = PAGES - 1; i >= 0; i--) {
		good &= intact(i);
		if (i % 3 == 0)
			fill(i, 2);
	}
	check("read back downwards", good);
	for (good = 1, i = 0; i < PAGES; i++)
		good &= intact(i);
	check("read back upwards after changes", good);
	if ((pid = sys(2)) == 0) {
		for (good = 1, i = 0; i < PAGES; i++) {
			good &= intact(i);
			if (i % 5 == 0)
				fill(i, 3);
		}
		for (i = 0; i < PAGES; i += 5)
			good &= intact(i);
		sys(1, !good);
	}
	for (good = 1, i = 0; i < PAGES; i++)
		good &= intact(i);
	check("child with its own changes", finish(pid) == 0);
	check("parent beside it", good);
	for (good = 1, i = 0; i < PAGES; i += 5)
		good &= intact(i);
	check("child's changes stay in the child", good);
	number("reads from swap: ", in = counter(SWAPIN) - in);
	number("pages written to swap: ", out = counter(SWAPOUT) - out);
	check("swap was used", in > 500 && out > 500);
	say(failures ? "SWAP FAILED\n" : "SWAP PASSED\n");
	sys(1, failures != 0);
}
