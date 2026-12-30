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

static Bool
nanoCardInit(KdCardInfo *card)
{

	if ((fb = open("/dev/fb0", O_RDWR)) < 0) {
		ErrorF("/dev/fb0: %s\n", strerror(errno));
		return (FALSE);
	}
	picture = mmap(NULL, FBIO_SIZE, PROT_READ | PROT_WRITE, MAP_SHARED, fb, 0);
	if (picture == (CARD8 *)MAP_FAILED) {
		ErrorF("/dev/fb0: %s\n", strerror(errno));
		close(fb);
		return (FALSE);
	}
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
	screen->width = FBIO_WIDTH;
	screen->height = FBIO_HEIGHT;
	screen->rate = 60;
	screen->softCursor = TRUE;
	screen->fb[0].depth = depth;
	screen->fb[0].bitsPerPixel = depth;
	screen->fb[0].visuals = 1 << StaticGray;
	screen->fb[0].pixelStride = FBIO_WIDTH;
	screen->fb[0].byteStride = FBIO_WIDTH * depth / 8;
	screen->fb[0].frameBuffer = picture;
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

static KdCardFuncs nanoFuncs = {
	nanoCardInit, nanoScreenInit, nanoInitScreen, nanoPreserve, nanoEnable,
	nanoDPMS, nanoDisable, nanoPreserve, nanoScreenFini, nanoCardFini,
	0, 0, 0, 0, 0,			/* cursor */
	0, 0, 0, 0, 0,			/* acceleration */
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
