/*
 * Display and input of the nano68k system for KDrive. Behavior: docs/os/xserver.md
 */
#include "kdrive.h"
#include "kkeymap.h"
#include <X11/keysym.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <errno.h>
#include <signal.h>
#include <termios.h>
#include "fbio.h"

/* ---- display ---- */

static int fb = -1;
static CARD8 *picture;
static volatile CARD32 *regs;		/* NULL: no drawing circuit, the CPU draws */
static int turn = -1;			/* -turn N; -1: leave the direction as it is */
static struct fbio_geom geom;		/* the picture, docs/os/portrait.md */

static Bool
nanoCardInit(KdCardInfo *card)
{

	if ((fb = open("/dev/fb0", O_RDWR)) < 0) {
		ErrorF("/dev/fb0: %s\n", strerror(errno));
		return (FALSE);
	}
	/* A kernel without the call can only show landscape. */
	if (turn >= 0 && ioctl(fb, FBIOSTURN, &turn) < 0) {
		if (errno != ENOTTY) {
			ErrorF("-turn %d: %s\n", turn, strerror(errno));
			close(fb);
			return (FALSE);
		}
		if (turn != 0)
			ErrorF("-turn %d: the kernel cannot turn, landscape\n", turn);
	}
	picture = mmap(NULL, FBIO_SIZE, PROT_READ | PROT_WRITE, MAP_SHARED, fb, 0);
	if (picture == (CARD8 *)MAP_FAILED) {
		ErrorF("/dev/fb0: %s\n", strerror(errno));
		close(fb);
		return (FALSE);
	}
	regs = (volatile CARD32 *)mmap(NULL, FBIO_REGS_SIZE, PROT_READ | PROT_WRITE, MAP_SHARED, fb, FBIO_REGS);
	if (regs == (volatile CARD32 *)MAP_FAILED || getenv("XNANO_CPU") != NULL)
		regs = NULL;
	ErrorF("Drawing with the %s\n", regs != NULL ? "BitBLT circuit" : "CPU");
	return (TRUE);
}

static Bool
nanoScreenInit(KdScreenInfo *screen)
{
	int depth = screen->fb[0].depth;

	if (depth == 0)
		depth = 2;
	if (depth > 2) {
		ErrorF("The display has 1 or 2 bits per pixel\n");
		return (FALSE);
	}
	/* The line length depends on the depth, so set that first. */
	if (ioctl(fb, FBIOSDEPTH, &depth) < 0) {
		ErrorF("/dev/fb0: %s\n", strerror(errno));
		return (FALSE);
	}
	if (ioctl(fb, FBIOGGEOM, &geom) < 0) {
		if (errno != ENOTTY) {
			ErrorF("/dev/fb0: %s\n", strerror(errno));
			return (FALSE);
		}
		geom.width = FBIO_WIDTH;
		geom.height = FBIO_HEIGHT;
		geom.stride = FBIO_WIDTH * depth / 8;
	}
	screen->width = geom.width;
	screen->height = geom.height;
	screen->rate = 60;
	screen->softCursor = TRUE;
	screen->fb[0].depth = depth;
	screen->fb[0].bitsPerPixel = depth;
	screen->fb[0].visuals = 1 << StaticGray;
	/* A portrait line is longer than the picture is wide. */
	screen->fb[0].pixelStride = geom.stride * 8 / depth;
	screen->fb[0].byteStride = geom.stride;
	screen->fb[0].frameBuffer = picture;
	screen->dumb = regs == NULL || depth != 2;	/* the circuit has 2 bits only */
	return (TRUE);
}

static Bool
nanoInitScreen(ScreenPtr screen)
{

	return (TRUE);
}

static void
nanoPreserve(KdCardInfo *card)
{
}

static Bool
nanoEnable(ScreenPtr pScreen)
{
	KdScreenPriv(pScreen);

	return (ioctl(fb, FBIOSDEPTH, &pScreenPriv->screen->fb[0].depth) == 0);
}

static Bool
nanoDPMS(ScreenPtr screen, int mode)
{

	return (FALSE);
}

static void
nanoDisable(ScreenPtr screen)
{
}

static void
nanoCardFini(KdCardInfo *card)
{

	munmap(picture, FBIO_SIZE);
	close(fb);
}

static void
nanoScreenFini(KdScreenInfo *screen)
{
}

/* Fixed gray levels. */
static void
nanoGetColors(ScreenPtr pScreen, int n, int count, xColorItem *c)
{
	KdScreenPriv(pScreen);
	int top = (1 << pScreenPriv->screen->fb[0].depth) - 1;

	for (; count > 0; count--, c++)
		c->red = c->green = c->blue = c->pixel * 65535 / top;
}

static void
nanoPutColors(ScreenPtr screen, int n, int count, xColorItem *c)
{
}

/* ---- BitBLT circuit: docs/video/display138.md ---- */

#define STATUS		(0x10 / 4)
#define  BUSY		0x08
#define DST		(0x40 / 4)
#define DBASE		(0x44 / 4)
#define SRC		(0x48 / 4)
#define SBASE		(0x4c / 4)
#define PITCH		(0x50 / 4)
#define SIZE		(0x54 / 4)
#define COLOR		(0x58 / 4)
#define COMMAND		(0x5c / 4)
#define  FILL		0
#define  COPY		1
#define  ROP(r)		((r) << 2)
#define PAIR(y, x)	((CARD32)(y) << 16 | (x))

static CARD32 command;

static void
nanoSync(ScreenPtr screen)
{

	while (regs[STATUS] & BUSY)
		;
}

/* Raster operation of the circuit for one of X, or -1. */
static int
nanoRop(int alu, Pixel planemask)
{

	if ((planemask & 3) != 3)
		return (-1);
	switch (alu) {
	case GXcopy:	return (0);
	case GXxor:	return (1);
	case GXand:	return (2);
	case GXor:	return (3);
	}
	return (-1);
}

/* What stays the same for all commands of the server; another program may have used the circuit. */
static void
nanoPrepare(void)
{

	nanoSync(NULL);
	regs[DBASE] = regs[SBASE] = 0;
	regs[PITCH] = PAIR(geom.stride, geom.stride);
}

static Bool
nanoPrepareSolid(DrawablePtr drawable, int alu, Pixel planemask, Pixel fg)
{
	int rop;

	switch (alu) {
	case GXclear:	alu = GXcopy; fg = 0; break;
	case GXset:	alu = GXcopy; fg = 3; break;
	case GXinvert:	alu = GXxor; fg = 3; break;
	}
	if ((rop = nanoRop(alu, planemask)) < 0)
		return (FALSE);
	nanoPrepare();
	regs[COLOR] = fg & 3;
	command = FILL | ROP(rop);
	return (TRUE);
}

static void
nanoSolid(int x1, int y1, int x2, int y2)
{

	nanoSync(NULL);
	regs[DST] = PAIR(y1, x1);
	regs[SIZE] = PAIR(y2 - y1, x2 - x1);
	regs[COMMAND] = command;
}

static Bool
nanoPrepareCopy(DrawablePtr src, DrawablePtr dst, Bool upsidedown, Bool reverse, int alu, Pixel planemask)
{
	int rop;

	if ((rop = nanoRop(alu, planemask)) < 0)
		return (FALSE);
	nanoPrepare();
	command = COPY | ROP(rop);
	return (TRUE);
}

/* The circuit itself takes care of overlap. */
static void
nanoCopy(int srcx, int srcy, int dstx, int dsty, int width, int height)
{

	nanoSync(NULL);
	regs[SRC] = PAIR(srcy, srcx);
	regs[DST] = PAIR(dsty, dstx);
	regs[SIZE] = PAIR(height, width);
	regs[COMMAND] = command;
}

static void
nanoDone(void)
{
}

/* kaa.c names it, but the server is built without 24 bits per pixel. Never called. */
void
fbGlyph24(FbBits *dst, FbStride dstStride, int dstBpp, FbStip *stip, FbBits fg, int x, int height)
{
}

static KaaScreenPrivRec nanoKaa = {
	nanoPrepareSolid, nanoSolid, nanoDone, nanoPrepareCopy, nanoCopy, nanoDone
};

static Bool
nanoInitAccel(ScreenPtr screen)
{

	return (kaaDrawInit(screen, &nanoKaa));
}

static void
nanoAccel(ScreenPtr screen)
{

	if (regs != NULL)
		nanoSync(screen);
}

static KdCardFuncs nanoFuncs = {
	nanoCardInit, nanoScreenInit, nanoInitScreen, nanoPreserve, nanoEnable,
	nanoDPMS, nanoDisable, nanoPreserve, nanoScreenFini, nanoCardFini,
	0, 0, 0, 0, 0,			/* cursor */
	nanoInitAccel, nanoAccel, nanoAccel, nanoAccel, nanoAccel,
	nanoGetColors, nanoPutColors
};

/* ---- keyboard: characters from a terminal ---- */

/* Scan codes: position in this list + 1. Letters have only their capital, as X wants. */
static const char plain[] = "1234567890-=[];'`\\,./ QWERTYUIOPASDFGHJKLZXCVBNM";
static const char shifted[] = "!@#$%^&*()_+{}:\"~|<>? ";
#define CHARS	(sizeof(plain) - 1)
#define PAIRS	(sizeof(shifted) - 1)

static const KeySym others[] = {
	XK_Return, XK_Tab, XK_BackSpace, XK_Escape, XK_Shift_L, XK_Control_L,
	XK_Up, XK_Down, XK_Right, XK_Left
};
enum { RETURN = CHARS + 1, TAB, BACKSPACE, ESCAPE, SHIFT, CONTROL, UP };
#define KEYS	(CHARS + sizeof(others) / sizeof(others[0]))

static struct termios saved;
static int keyboard;
static int raw;
static int input = -1;		/* standard input; the server closes the original */

static void
nanoKeyLoad(void)
{
	int i;

	kdMinScanCode = 1;
	kdMaxScanCode = KEYS;
	kdKeymapWidth = 2;
	for (i = 0; i < KEYS; i++) {
		kdKeymap[2 * i] = i < CHARS ? plain[i] : others[i - CHARS];
		kdKeymap[2 * i + 1] = i < PAIRS ? shifted[i] : NoSymbol;
	}
}

static void
strike(int code, int with)
{

	if (with)
		KdEnqueueKeyboardEvent(with, FALSE);
	KdEnqueueKeyboardEvent(code, FALSE);
	KdEnqueueKeyboardEvent(code, TRUE);
	if (with)
		KdEnqueueKeyboardEvent(with, TRUE);
}

static void
type(int c)
{
	const char *p;

	if (c == 0 || c > 127)
		return;
	if (c == 034)
		GiveUp(SIGTERM);
	else if (c == '\r')
		strike(RETURN, 0);
	else if (c == '\t')
		strike(TAB, 0);
	else if (c == '\b' || c == 0177)
		strike(BACKSPACE, 0);
	else if (c == 033)
		strike(ESCAPE, 0);
	else if (c >= 'A' && c <= 'Z')
		strike(strchr(plain, c) - plain + 1, SHIFT);
	else if (c >= 'a' && c <= 'z')
		strike(strchr(plain, c - 'a' + 'A') - plain + 1, 0);
	else if (c < ' ') {
		if ((p = strchr(plain, c + '@')) != NULL ||
		    (p = strchr(shifted, c + '@')) == NULL)
			strike(p != NULL ? p - plain + 1 : ESCAPE, CONTROL);
		else
			strike(p - shifted + 1, CONTROL);
	} else if ((p = strchr(plain, c)) != NULL)
		strike(p - plain + 1, 0);
	else if ((p = strchr(shifted, c)) != NULL)
		strike(p - shifted + 1, SHIFT);
}

static void
nanoKeyRead(int fd, void *closure)
{
	static int state;	/* 1 after Escape, 2 after Escape [ */
	char buf[64];
	int i, n;

	while ((n = read(fd, buf, sizeof(buf))) > 0)
		for (i = 0; i < n; i++) {
			if (state == 2 && buf[i] >= 'A' && buf[i] <= 'D')
				strike(UP + buf[i] - 'A', 0);
			else if (state == 1 && buf[i] == '[') {
				state = 2;
				continue;
			} else if (buf[i] == 033 && i + 1 < n) {
				/* An arrow key arrives in one piece, or nearly. */
				state = 1;
				continue;
			} else {
				if (state != 0)
					type(033);
				if (state == 2)
					type('[');
				type(buf[i]);
			}
			state = 0;
		}
}

static int
nanoKeyInit(void)
{
	struct termios t;

	if (keyboard == 0)
		keyboard = KdAllocInputType();
	if (input < 0 || tcgetattr(input, &saved) < 0)
		return (0);
	t = saved;
	cfmakeraw(&t);
	t.c_oflag = saved.c_oflag;	/* messages stay readable */
	t.c_cc[VMIN] = 1;
	t.c_cc[VTIME] = 0;
	if (tcsetattr(input, TCSAFLUSH, &t) < 0)
		return (0);
	raw = 1;
	KdRegisterFd(keyboard, input, nanoKeyRead, NULL);
	return (1);
}

static void
nanoKeyFini(void)
{

	KdUnregisterFds(keyboard, FALSE);
	if (raw)
		tcsetattr(input, TCSANOW, &saved);
	raw = 0;
}

static void
nanoLeds(int leds)
{
}

static void
nanoBell(int volume, int pitch, int duration)
{
}

static KdKeyboardFuncs nanoKeyboard = {
	nanoKeyLoad, nanoKeyInit, nanoLeds, nanoBell, nanoKeyFini, 0
};

/* ---- the rest ---- */

int
main(int argc, char **argv, char **envp)
{

	input = dup(0);
	return (dixMain(argc, argv, envp));
}

static int
nanoZero(void)
{

	return (1);
}

static void
nanoNothing(void)
{
}

static Bool
nanoSpecialKey(KeySym sym)
{

	return (FALSE);
}

static KdMouseFuncs nanoMouse = { nanoZero, nanoNothing };
static KdOsFuncs nanoOs = {
	nanoZero, nanoNothing, nanoSpecialKey, nanoNothing, nanoNothing
};

void
InitCard(char *name)
{
	KdCardAttr attr;

	memset(&attr, 0, sizeof(attr));
	KdCardInfoAdd(&nanoFuncs, &attr, 0);
}

void
InitOutput(ScreenInfo *info, int argc, char **argv)
{

	KdInitOutput(info, argc, argv);
}

void
InitInput(int argc, char **argv)
{

	KdInitInput(&nanoMouse, &nanoKeyboard);
}

int
ddxProcessArgument(int argc, char **argv, int i)
{

	/* -turn 0|1|2: the direction of the picture; it stays after the server. */
	if (strcmp(argv[i], "-turn") == 0) {
		const char *n = i + 1 < argc ? argv[i + 1] : "";

		if (n[0] < '0' || n[0] > '2' || n[1] != '\0')
			FatalError("-turn needs 0, 1 or 2\n");
		turn = n[0] - '0';
		return (2);
	}
	return (KdProcessArgument(argc, argv, i));
}

void
OsVendorInit(void)
{

	KdOsInit(&nanoOs);
}

/* Called by kdrive.c; belongs to the RENDER extension, which is left out. */
Bool
PictureSetSubpixelOrder(ScreenPtr screen, int order)
{

	return (TRUE);
}
