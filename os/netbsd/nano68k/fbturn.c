/*
 * /sbin/fbturn: the direction of the display, docs/os/portrait.md.
 * fbturn prints it; fbturn 0, 1 or 2 sets it. No libc, like the test programs.
 */
#include "user.h"
#include "files/fbio.h"

static void
fail(const char *why)
{
	int n;

	for (n = 0; why[n]; n++)
		;
	sys(4, 2, why, n);
	sys(1, 1);
}

/* The stack at the start holds argc and then argv, as arguments of a C function. */
void
begin(int argc, char *name, char *arg)
{
	struct fbio_geom g;
	char text[3] = { 0, '\n', 0 };
	int fd, turn = 0, set = argc == 2;

	if (argc > 2 || (set && (arg[0] < '0' || arg[0] > '2' || arg[1] != 0)))
		fail("fbturn: usage: fbturn [0 | 1 | 2]\n");
	if (set)
		turn = arg[0] - '0';
	if ((fd = sys(5, "/dev/fb0", 2)) < 0)
		fail("fbturn: cannot open /dev/fb0 (is the X server running?)\n");
	if (set && sys(54, fd, FBIOSTURN, &turn) < 0)
		fail("fbturn: cannot turn the display\n");
	if (!set && sys(54, fd, FBIOGGEOM, &g) < 0)
		fail("fbturn: cannot ask the direction\n");
	/* Closing clears the screen: print after it. */
	sys(6, fd);
	if (!set) {
		text[0] = '0' + g.turn;
		say(text);
	}
	sys(1, 0);
}
