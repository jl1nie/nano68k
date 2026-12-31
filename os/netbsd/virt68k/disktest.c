/*
 * Raw disk test for the driver nsdh: transfers of 512 bytes to 128 KiB between a scratch partition and
 * buffers at any even offset, so that DMA into the buffer itself and through the driver's own buffer
 * are both used. Bytes around each buffer must survive.
 *
 * disktest DEVICE ROUNDS: DESTROYS the partition from its byte 65536 to 4 MiB. (The program itself may be stored in front.)
 */
#include "user.h"

#define FIRST	128			/* sectors */
#define COUNT	8064
#define MAXLEN	(128 * 1024)
#define GUARD	64

static u32 seed = 12345;
static u8 gen[COUNT];			/* what each sector holds; 0: not written */

static u32
rnd(void)
{

	seed = seed * 1103515245 + 12345;
	return (seed >> 12);
}

/* Word i of a sector */
#define WORD(s, g, i)	((((s) * 251 + (g)) << 7) + (i) * 0x01010101)

static void
number(const char *what, u32 v)
{
	char b[12];
	int i = 11;

	b[i] = 0;
	do
		b[--i] = '0' + v % 10;
	while ((v /= 10) != 0);
	say(what);
	say(b + i);
}

static int
same(const u8 *p, int s, int n)
{
	int k, i;

	for (k = 0; k < n; k++, s++, p += 512)
		for (i = 0; i < 128; i++)
			if (gen[s] != 0 && *(const u32 *)(p + 4 * i) != WORD(s, gen[s], i)) {
				number("sector ", s);
				number(" word ", i);
				number(" is ", *(const u32 *)(p + 4 * i));
				number(", want ", WORD(s, gen[s], i));
				say("\n");
				return (0);
			}
	return (1);
}

void
begin(int argc, char *name)
{
	char **volatile argv = &name;	/* volatile: hide from gcc that name is one of several */
	int fd, rounds, r, s, n, off, k, i, w, bad = 0, direct = 0, bounced = 0;
	u8 *area, *p;
	const char *q;

	if (argc != 3) {
		say("usage: disktest DEVICE ROUNDS\n");
		sys(1, 2);
	}
	for (rounds = 0, q = argv[2]; *q; q++)
		rounds = rounds * 10 + *q - '0';
	fd = sys(5, argv[1], 2, 0);
	check("open", fd >= 0);
	if (fd < 0)
		sys(1, 1);
	area = map(0x20000000, MAXLEN / PAGE + 4, 3);
	for (r = 0; r < rounds && !bad; r++) {
		n = rnd() % 4 == 0 ? rnd() % 256 + 1 : rnd() % 24 + 1;
		s = rnd() % (COUNT - n + 1);
		off = GUARD + rnd() % (2 * PAGE) / 2 * 2;
		if (rnd() % 2)
			off = (off + 15) & ~15;
		if (off & 15)
			bounced++;
		else
			direct++;
		p = area + off;
		w = rnd() % 5 < 3;
		for (i = -GUARD; i < 0; i++)
			p[i] = p[n * 512 - i - 1] = i * 7 + r;
		if (w)
			for (k = 0; k < n; k++) {
				if (++gen[s + k] == 0)
					gen[s + k] = 1;
				for (i = 0; i < 128; i++)
					*(u32 *)(p + 512 * k + 4 * i) = WORD(s + k, gen[s + k], i);
			}
		i = sys(w ? 174 : 173, fd, p, n * 512, 0, 0, (FIRST + s) * 512);
		if (i != n * 512) {
			number(w ? "write returns " : "read returns ", i);
			say("\n");
			bad = 1;
		}
		if (!same(p, s, n))
			bad = 1;
		for (i = -GUARD; i < 0; i++)
			if (p[i] != (u8)(i * 7 + r) || p[n * 512 - i - 1] != (u8)(i * 7 + r))
				bad = 2;
		if (bad)
			number("round ", r), number(" sector ", s), number(" count ", n), number(" offset ", off), number(" write ", w), say("\n");
	}
	check("contents", bad != 1);
	check("memory around the buffers", bad != 2);
	for (s = 0; s < COUNT; s += 256) {
		n = COUNT - s < 256 ? COUNT - s : 256;
		if (sys(173, fd, area, n * 512, 0, 0, (FIRST + s) * 512) != n * 512 || !same(area, s, n))
			bad = 3;
	}
	check("all sectors at the end", bad != 3);
	number("disktest: ", direct);
	number(" aligned, ", bounced);
	number(" not aligned, failures ", failures);
	say("\n");
	sys(1, failures != 0);
}
