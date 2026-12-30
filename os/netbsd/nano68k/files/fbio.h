/*
 * /dev/fb0 of the nano68k system. Behavior: docs/os/xserver.md
 */
#ifndef _NANO68K_FBIO_H_
#define _NANO68K_FBIO_H_

#include <sys/ioccom.h>

#define FBIOSDEPTH	_IOW('F', 100, int)	/* bits per pixel, 1 or 2 */
#define FBIO_WIDTH	1280
#define FBIO_HEIGHT	720
#define FBIO_SIZE	0x40000

#endif
