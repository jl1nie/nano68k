/*
 * Display of the nano68k system: text on the framebuffer, a copy of what the serial console sends.
 * Behavior: docs/os/nano68k-port.md. A program can take the screen over: docs/os/xserver.md
 */
#include <sys/param.h>
#include <sys/systm.h>
#include <sys/device.h>
#include <sys/conf.h>
#include <sys/errno.h>
#include <sys/ioctl.h>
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

#define WIDTH	1280
#define HEIGHT	720
#define STRIDE	(WIDTH / 8)
#define MEMORY	((u_char *)FB_MEMORY)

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

static void
fb_control(int bits)
{

#ifdef NANO138
	REG4(VIDEO_BASE, VIDEO_PALETTE) = 0xffaa5500;
	REG4(VIDEO_BASE, VIDEO_CTRL) = bits;
#else
	REG2(VIDEO_BASE, VIDEO_CTRL) = bits;
#endif
}

/*
 * Called once, before the first kernel message.
 */
void
fb_init(void)
{
	struct rasops_info *ri = &fb_ri;

	ri->ri_depth = 1;
	ri->ri_bits = MEMORY;
	ri->ri_width = WIDTH;
	ri->ri_height = HEIGHT;
	ri->ri_stride = STRIDE;
	ri->ri_flg = RI_CLEAR;
	if (rasops_init(ri, HEIGHT / 8, WIDTH / 8) != 0)
		return;
	fb_slowcopy = ri->ri_ops.copyrows;
	ri->ri_ops.copyrows = fb_copyrows;
	fb_screen.ncols = ri->ri_cols;
	fb_screen.nrows = ri->ri_rows;
	fb_screen.textops = &ri->ri_ops;
	fb_screen.fontwidth = ri->ri_font->fontwidth;
	fb_screen.fontheight = ri->ri_font->fontheight;
	fb_screen.capabilities = ri->ri_caps;
	(*ri->ri_ops.alloc_attr)(ri, 0, 0, 0, &fb_attr);
	fb_emul = wsemul_pick("vt100");
	fb_cookie = (*fb_emul->cnattach)(&fb_screen, ri, 0, 0, fb_attr);
	fb_show();
	fb_control(VIDEO_ON);		/* 1280x720, 1 bit */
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
	if (next + HEIGHT * STRIDE > MEMORY + FB_SIZE) {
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

	printf(": %dx%d, %d columns, %d rows, copy of the console\n", WIDTH, HEIGHT,
	    fb_ri.ri_cols, fb_ri.ri_rows);
	/* Memory can be allocated now: line drawing characters and tabs. */
	if (fb_emul != NULL)
		fb_cookie = (*fb_emul->attach)(1, &fb_screen, &fb_ri, 0, 0,
		    NULL, fb_attr);
}

/*
 * Empty picture with 1 or 2 bits per pixel from the start of the memory.
 */
static void
fb_mode(int depth)
{

#ifdef NANO138
	/* The program may have died while the circuit was drawing. */
	while (REG4(VIDEO_BASE, VIDEO_STATUS) & VIDEO_BLITBUSY)
		;
#endif
	fb_control(0);			/* the depth changes only while off */
	memset(MEMORY, 0, FB_SIZE);
	fb_ri.ri_bits = MEMORY;
	fb_shown = NULL;
	fb_show();
	fb_control(VIDEO_ON | (depth == 2 ? VIDEO_2BIT : 0));
}

int
fbopen(dev_t dev, int flag, int mode, struct proc *p)
{

	if (minor(dev) != 0 || fb_emul == NULL)
		return (ENXIO);
	if (fb_taken)
		return (EBUSY);
	fb_taken = 1;
	fb_mode(2);
	return (0);
}

int
fbclose(dev_t dev, int flag, int mode, struct proc *p)
{

	fb_mode(1);
	fb_taken = 0;
	(*fb_emul->reset)(fb_cookie, WSEMUL_RESET);
	fb_output("\033[H\033[J", 6);
	return (0);
}

int
fbioctl(dev_t dev, u_long cmd, caddr_t data, int flag, struct proc *p)
{
	int depth;

	if (cmd != FBIOSDEPTH)
		return (ENOTTY);
	depth = *(int *)data;
	if (depth != 1 && depth != 2)
		return (EINVAL);
	fb_mode(depth);
	return (0);
}

paddr_t
fbmmap(dev_t dev, off_t off, int prot)
{

#ifdef NANO138
	if (off == FBIO_REGS && (REG4(VIDEO_BASE, VIDEO_STATUS) & VIDEO_BLIT))
		return (m68k_btop(VIDEO_BASE));
#endif
	if (off < 0 || off >= FB_SIZE)
		return (-1);
	return (m68k_btop(FB_PHYS + off));
}

int
fbpoll(dev_t dev, int events, struct proc *p)
{

	return (0);
}
