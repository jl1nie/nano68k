/*
 * /sbin/fbshot: the picture on the screen as text on the standard output, docs/host/README.md. No libc, like the
 * test programs.
 */
#include "user.h"
#include "files/fbio.h"
#include "fbpack.h"

static u32 copy[FBIO_SIZE / 4];		/* the picture, so that drawing during the transfer does not matter */

static void
fail(const char *why)
{
	int n;

	for (n = 0; why[n]; n++)
		;
	sys(4, 2, why, n);
	sys(1, 1);
}

static void
put(const char *text, int len)
{
	int n;

	for (; len > 0; text += n, len -= n)
		if ((n = sys(4, 1, text, len)) <= 0)
			fail("fbshot: cannot write\n");
}

void
begin(int argc, char *name, char *arg)
{
	struct fbio_geom g;
	const u32 *from;
	u32 *to = copy;
	u8 *screen;
	int fd, start, size, n;

	if (argc > 1)
		fail("fbshot: usage: fbshot\n");
	if ((fd = sys(5, "/dev/fbview", 0)) < 0)
		fail("fbshot: cannot open /dev/fbview\n");
	if (sys(54, fd, FBIOGGEOM, &g) < 0 || sys(54, fd, FBIOGSTART, &start) < 0)
		fail("fbshot: cannot ask for the picture's size and place\n");
	size = g.stride * g.height;
	if (size > sizeof(copy) || g.width * g.depth / 8 > FBPACK_LINE)
		fail("fbshot: the picture is too large\n");
	/* mmap(0, length, PROT_READ, MAP_SHARED, fd, pad, offset 0) */
	screen = (u8 *)sys(197, 0, (start + size + PAGE - 1) & ~(PAGE - 1), 1, 1, fd, 0, 0, 0);
	if (screen == (u8 *)-1)
		fail("fbshot: cannot map the picture\n");
	from = (const u32 *)(screen + start);
	for (n = size / 4; n >= 8; n -= 8) {
		*to++ = *from++; *to++ = *from++; *to++ = *from++; *to++ = *from++;
		*to++ = *from++; *to++ = *from++; *to++ = *from++; *to++ = *from++;
	}
	while (n-- > 0)
		*to++ = *from++;
	fbpack((const u8 *)copy, g.width, g.height, g.depth, g.turn, g.stride, put);
	sys(1, 0);
}
