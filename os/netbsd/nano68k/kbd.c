/*
 * /sbin/kbd: the keyboard layout, sysctl machdep.keyboard. kbd prints it; kbd us or kbd jp sets it. The sysctl(8) of the
 * official sets does not know the name. No libc, like the test programs.
 */
#include "user.h"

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
	int mib[2] = { 7, 2 };		/* CTL_MACHDEP, CPU_KEYBOARD */
	int layout = 0, size = sizeof(layout), set = argc == 2;

	if (set) {
		if (arg[0] == 'u' && arg[1] == 's' && arg[2] == 0)
			layout = 0;
		else if (arg[0] == 'j' && arg[1] == 'p' && arg[2] == 0)
			layout = 1;
		else
			argc = 3;
	}
	if (argc > 2)
		fail("kbd: usage: kbd [us | jp]\n");
	/* __sysctl(mib, 2, old, oldlen, new, newlen) */
	if (set ? sys(202, mib, 2, 0, 0, &layout, sizeof(layout)) < 0 : sys(202, mib, 2, &layout, &size, 0, 0) < 0)
		fail("kbd: cannot reach the kernel's layout\n");
	if (!set)
		say(layout == 1 ? "jp\n" : "us\n");
	sys(1, 0);
}
