/*
 * /dev/fb0 and /dev/fbview (minor 1, looking only) of the nano68k system. Behavior: docs/os/xserver.md
 */
#ifndef _NANO68K_FBIO_H_
#define _NANO68K_FBIO_H_

#include <sys/ioccom.h>

#define FBIOSDEPTH	_IOW('F', 100, int)	/* bits per pixel, 1 or 2 */
#define FBIO_WIDTH	1280
#define FBIO_HEIGHT	720
#define FBIO_SIZE	0x40000

/*
 * Direction of the picture, docs/os/portrait.md: 0 landscape, 1 and 2 portrait for a monitor turned
 * clockwise and counterclockwise. FBIO_WIDTH and FBIO_HEIGHT are those of landscape.
 */
#define FBIOSTURN	_IOW('F', 101, int)
#define FBIOGGEOM	_IOR('F', 102, struct fbio_geom)
struct fbio_geom {
	int	width, height;		/* pixels */
	int	stride;			/* bytes from line to line at the present depth */
	int	depth;
	int	turn;
	int	can_turn;		/* the circuit knows portrait */
};

/* Offset in bytes of the first line shown: 0 under a program, the text display scrolls by moving it. */
#define FBIOGSTART	_IOR('F', 103, int)

/*
 * Where mmap has the display's registers, one page, on systems with a drawing circuit that cannot
 * leave the framebuffer; elsewhere mmap fails. Registers: docs/video/display138.md
 */
#define FBIO_REGS	0x100000
#define FBIO_REGS_SIZE	0x1000

#endif
