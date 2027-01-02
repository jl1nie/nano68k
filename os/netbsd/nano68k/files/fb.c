/*
 * Display of the nano68k system: text on the framebuffer, a copy of what the serial console sends.
 * Behavior: docs/os/nano68k-port.md. A program can take the screen over: docs/os/xserver.md
 * Portrait, for a monitor turned by 90 degrees: docs/os/portrait.md
 */
#include "opt_fbturn.h"

#include <sys/param.h>
#include <sys/systm.h>
#include <sys/device.h>
#include <sys/conf.h>
#include <sys/errno.h>
#include <sys/fcntl.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/proc.h>

#include <dev/wscons/wsconsio.h>
#include <dev/wscons/wsdisplayvar.h>
#include <dev/wscons/wsemulvar.h>
#include <dev/wsfont/wsfont.h>
#include <dev/rasops/rasops.h>

#include <machine/cpu.h>
#include <machine/autoconf.h>
#include <machine/nanoreg.h>
#include <machine/fbio.h>

#define MEMORY	((u_char *)FB_MEMORY)
#define FB_VIEW	1		/* the minor of /dev/fbview, which only looks */

static int	fb_match(struct device *, struct cfdata *, void *);
static void	fb_attach(struct device *, struct device *, void *);
static void	fb_copyrows(void *, int, int, int);

const struct cfattach fb_ca = {
	sizeof(struct device), fb_match, fb_attach
};

static struct rasops_info fb_ri;
static struct wsscreen_descr fb_screen = { "160x45" };
static const struct wsemul_ops *fb_emul;	/* NULL: display not in use */
static void *fb_cookie;
static void (*fb_slowcopy)(void *, int, int, int);
static long fb_attr;
static u_char *fb_shown;
static int fb_taken;			/* a program has the screen */

/* The picture as it is now. The direction belongs to the display and stays after close. */
static int fb_turn;			/* 0 landscape, 1 and 2 portrait */
static int fb_depth = 1;		/* bits per pixel */
static int fb_textturn;			/* direction the text display is laid out for */
static int fb_width = 1280, fb_height = 720;
static int fb_rowbytes = 160;		/* from line to line with one bit */

cdev_decl(fb);

static void
fb_show(void)
{

	if (fb_shown == fb_ri.ri_bits)
		return;
	fb_shown = fb_ri.ri_bits;
	/* Taken over at the start of the next frame. */
#ifdef NANO138
	REG4(VIDEO_BASE, VIDEO_START) = fb_shown - MEMORY;
#else
	REG2(VIDEO_BASE, VIDEO_START) = (fb_shown - (u_char *)FB_WINDOW) / 128;
#endif
}

static int
fb_canturn(void)
{

#ifdef NANO138
	return ((REG4(VIDEO_BASE, VIDEO_STATUS) & VIDEO_CANTURN) != 0);
#else
	return ((REG2(VIDEO_BASE, VIDEO_STATUS) & VIDEO_CANTURN) != 0);
#endif
}

/* VIDEO_BLIT and VIDEO_BLITBUSY */
static int
fb_blitstat(void)
{

#ifdef NANO138
	return (REG4(VIDEO_BASE, VIDEO_STATUS));
#else
	return (REG2(VIDEO_BASE, VIDEO_BLITSTAT));
#endif
}

/* Lines in portrait are wider than the picture: 96 bytes with one bit, 90 are shown. */
static void
fb_geometry(int turn)
{

	fb_turn = turn;
	fb_width = turn ? 720 : 1280;
	fb_height = turn ? 1280 : 720;
	fb_rowbytes = turn ? 96 : 160;
}

/* The direction goes with every write; it may only change in a write that leaves the display off. */
static void
fb_control(int bits)
{

	bits |= VIDEO_TURN(fb_turn);
#ifdef NANO138
	REG4(VIDEO_BASE, VIDEO_PALETTE) = 0xffaa5500;
	REG4(VIDEO_BASE, VIDEO_CTRL) = bits;
#else
	REG2(VIDEO_BASE, VIDEO_CTRL) = bits;
#endif
}

/*
 * Lay the text out for the present direction, on an empty screen, and start the emulator.
 */
static int
fb_text(void)
{
	struct rasops_info *ri = &fb_ri;

	ri->ri_depth = 1;
	ri->ri_bits = MEMORY;
	ri->ri_width = fb_rowbytes * 8;
	ri->ri_height = fb_height;
	ri->ri_stride = fb_rowbytes;
	ri->ri_flg = RI_CLEAR;
	if (rasops_init(ri, fb_height / 8, fb_rowbytes) != 0)
		return (-1);
	/*
	 * rasops draws only widths of whole longs, so it was given the whole line. The emulator
	 * gets the columns that can be seen: 90 in portrait.
	 */
	ri->ri_cols = fb_width / 8;
	fb_slowcopy = ri->ri_ops.copyrows;
	ri->ri_ops.copyrows = fb_copyrows;
	fb_screen.name = fb_turn ? "90x80" : "160x45";
	fb_screen.ncols = ri->ri_cols;
	fb_screen.nrows = ri->ri_rows;
	fb_screen.textops = &ri->ri_ops;
	fb_screen.fontwidth = ri->ri_font->fontwidth;
	fb_screen.fontheight = ri->ri_font->fontheight;
	fb_screen.capabilities = ri->ri_caps;
	(*ri->ri_ops.alloc_attr)(ri, 0, 0, 0, &fb_attr);
	fb_emul = wsemul_pick("vt100");
	fb_cookie = (*fb_emul->cnattach)(&fb_screen, ri, 0, 0, fb_attr);
	fb_textturn = fb_turn;
	return (0);
}

/*
 * Called once, before the first kernel message.
 */
void
fb_init(void)
{

#ifdef FB_TURN
	if ((FB_TURN) >= 1 && (FB_TURN) <= 2 && fb_canturn()) {
		fb_control(0);		/* the direction changes only while off */
		fb_geometry(FB_TURN);
	}
#endif
	if (fb_text() != 0)
		return;
	if (fb_turn != 0)
		fb_control(0);
	fb_show();
	fb_control(VIDEO_ON);		/* 1 bit */
}

/*
 * Draw text as a VT100 would. The caller prevents nested calls.
 */
void
fb_output(const u_char *text, int count)
{

	if (fb_emul == NULL || fb_taken)
		return;
	(*fb_emul->output)(fb_cookie, text, count, 0);
	fb_show();
}

/*
 * Copying the whole screen takes about 30 ms, so scroll by moving its start through the
 * framebuffer memory. Only at the end of that memory is the screen copied back.
 */
static void
fb_copyrows(void *cookie, int src, int dst, int n)
{
	struct rasops_info *ri = cookie;
	u_char *next = ri->ri_bits + src * ri->ri_yscale;

	if (dst != 0 || src <= 0 || src + n != ri->ri_rows) {
		(*fb_slowcopy)(cookie, src, dst, n);
		return;
	}
	if (next + ri->ri_height * ri->ri_stride > MEMORY + FB_SIZE) {
		bcopy(next, MEMORY, n * ri->ri_yscale);
		next = MEMORY;
	}
	ri->ri_bits = next;
}

static int
fb_match(struct device *parent, struct cfdata *cf, void *aux)
{
	struct mainbus_attach_args *ma = aux;

	return (cf->cf_unit == 0 && strcmp(ma->ma_name, "fb") == 0);
}

static void
fb_attach(struct device *parent, struct device *self, void *aux)
{

	printf(": %dx%d, %d columns, %d rows, copy of the console\n", fb_width, fb_height,
	    fb_ri.ri_cols, fb_ri.ri_rows);
	/* Memory can be allocated now: line drawing characters and tabs. */
	if (fb_emul != NULL)
		fb_cookie = (*fb_emul->attach)(1, &fb_screen, &fb_ri, 0, 0,
		    NULL, fb_attr);
}

/*
 * Empty picture with 1 or 2 bits per pixel from the start of the memory, in the direction given.
 */
static void
fb_mode(int depth, int turn)
{

	/* The program may have died while the circuit was drawing. */
	while (fb_blitstat() & VIDEO_BLITBUSY)
		;
	fb_control(0);			/* depth and direction change only while off */
	memset(MEMORY, 0, FB_SIZE);
	if (turn != fb_turn) {
		fb_geometry(turn);
		fb_control(0);
	}
	fb_depth = depth;
	fb_ri.ri_bits = MEMORY;
	fb_shown = NULL;
	fb_show();
	fb_control(VIDEO_ON | (depth == 2 ? VIDEO_2BIT : 0));
}

int
fbopen(dev_t dev, int flag, int mode, struct proc *p)
{

	if (fb_emul == NULL)
		return (ENXIO);
	if (minor(dev) == FB_VIEW)
		return ((flag & FWRITE) ? EACCES : 0);
	if (minor(dev) != 0)
		return (ENXIO);
	if (fb_taken)
		return (EBUSY);
	fb_taken = 1;
	fb_mode(2, fb_turn);
	return (0);
}

int
fbclose(dev_t dev, int flag, int mode, struct proc *p)
{

	u_int row, col;

	if (minor(dev) == FB_VIEW)
		return (0);
	fb_mode(1, fb_turn);
	if (fb_turn != fb_textturn) {
		/* Another size: the emulator's tables are per column and row. */
		(*fb_emul->detach)(fb_cookie, &row, &col);
		(void)fb_text();
		fb_cookie = (*fb_emul->attach)(1, &fb_screen, &fb_ri, 0, 0,
		    NULL, fb_attr);
	}
	fb_taken = 0;
	(*fb_emul->reset)(fb_cookie, WSEMUL_RESET);
	fb_output("\033[H\033[J", 6);
	return (0);
}

int
fbioctl(dev_t dev, u_long cmd, caddr_t data, int flag, struct proc *p)
{
	struct fbio_geom *g;
	int depth, turn;

	if (minor(dev) == FB_VIEW && (cmd == FBIOSDEPTH || cmd == FBIOSTURN))
		return (EPERM);
	switch (cmd) {
	case FBIOGSTART:
		/* Under a program this is 0; the text display scrolls by moving it. */
		*(int *)data = fb_shown - MEMORY;
		return (0);
	case FBIOSDEPTH:
		depth = *(int *)data;
		if (depth != 1 && depth != 2)
			return (EINVAL);
		fb_mode(depth, fb_turn);
		return (0);
	case FBIOSTURN:
		turn = *(int *)data;
		if (turn < 0 || turn > 2)
			return (EINVAL);
		if (turn != 0 && !fb_canturn())
			return (ENODEV);
		fb_mode(fb_depth, turn);
		return (0);
	case FBIOGGEOM:
		g = (struct fbio_geom *)data;
		g->width = fb_width;
		g->height = fb_height;
		g->stride = fb_rowbytes * fb_depth;
		g->depth = fb_depth;
		g->turn = fb_turn;
		g->can_turn = fb_canturn();
		return (0);
	}
	return (ENOTTY);
}

paddr_t
fbmmap(dev_t dev, off_t off, int prot)
{

	/* Opened for reading only, so the mapping cannot be raised to writing later either. */
	if (minor(dev) == FB_VIEW) {
		if (prot & PROT_WRITE)
			return (-1);
	} else if (off == FBIO_REGS && (fb_blitstat() & VIDEO_BLIT))
		return (m68k_btop(VIDEO_BASE));
	if (off < 0 || off >= FB_SIZE)
		return (-1);
	return (m68k_btop(FB_PHYS + off));
}

int
fbpoll(dev_t dev, int events, struct proc *p)
{

	return (0);
}
