/*
 * xtext: the quick text of Xnano against the old code, on the board
 * (docs/os/xserver.md, "Text with two bits per pixel", acceptance 2).
 * The same strings go into a window, which the quick code draws, and into
 * pixmaps with one bit per pixel, which the old code draws: once with
 * foreground 1 for the pixels of the text, once with background 1 for those
 * around it. So every pixel of the window is known.
 * Also runs on any server with depth 8, where it only tests itself.
 */
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define W	256
#define H	208
#define MAXS	20		/* strings of a picture */
#define BACK	1UL		/* where nothing is drawn */
#define COVER	2UL

enum { OFFSETS, GRAYS, EDGES };

static Display *dpy;
static Window win, cover;
static Pixmap two, ink, around;
static GC gc, one;
static XFontStruct *font;
static int asc, desc;		/* how far any string reaches */
static int cx = 61, cy = 37, cw = 130, ch = 110;	/* the covering window */
static unsigned long seed = 1;

static struct string {
	int x, y, n;
	unsigned long fg, bg;
	char c[64];
} str[MAXS];
static int nstr;

static int
rnd(int n)
{

	seed = (seed * 1103515245UL + 12345UL) & 0xffffffffUL;
	return ((int)((seed >> 16) & 0x7fff) * n >> 15);
}

/*
 * A row of an image, one pixel per byte. XGetPixel alone would take longer
 * than everything else.
 */
static void
unpack(XImage *im, int y, unsigned char *p)
{
	unsigned char *s = (unsigned char *)im->data + y * im->bytes_per_line;
	int x, msb = im->byte_order == MSBFirst;

	if (im->bits_per_pixel == 8)
		memcpy(p, s, im->width);
	else if (im->bits_per_pixel == 4)
		for (x = 0; x < im->width; x++)
			p[x] = s[x / 2] >> (((x & 1) ^ msb) * 4) & 15;
	else if (im->bits_per_pixel == 1 && im->bitmap_bit_order == im->byte_order)
		for (x = 0; x < im->width; x++)
			p[x] = s[x / 8] >> (msb ? 7 - (x & 7) : x & 7) & 1;
	else
		for (x = 0; x < im->width; x++)
			p[x] = XGetPixel(im, x, y);
}

static XImage *
get(Drawable d, int w, int h)
{
	XImage *im = XGetImage(dpy, d, 0, 0, w, h, AllPlanes, ZPixmap);

	if (im == NULL) {
		printf("XTEXT FAILED: no image\n");
		exit(1);
	}
	return (im);
}

static void
draw(Drawable d, GC g, int image, unsigned long fg, unsigned long bg, struct string *s)
{

	XSetForeground(dpy, g, fg);
	XSetBackground(dpy, g, bg);
	if (image)
		XDrawImageString(dpy, d, g, s->x, s->y, s->c, s->n);
	else
		XDrawString(dpy, d, g, s->x, s->y, s->c, s->n);
}

/* Strings one below the other, none touching another. */
static void
lay(int what)
{
	int lh, i, j, most, len;
	struct string *s;

	asc = font->max_bounds.ascent > font->ascent ?
	    font->max_bounds.ascent : font->ascent;
	desc = font->max_bounds.descent > font->descent ?
	    font->max_bounds.descent : font->descent;
	lh = asc + desc;
	/* Inside the picture, else the old code draws the string there too. */
	len = (W - 80) / font->max_bounds.width;
	most = H / lh;
	nstr = what == EDGES ? most - 1 : 16;
	if (nstr > most)
		nstr = most;
	for (i = 0; i < nstr; i++) {
		s = &str[i];
		s->n = rnd(len) + 1;
		for (j = 0; j < s->n; j++)	/* some are missing in the font */
			s->c[j] = rnd(4) ? ' ' + rnd(95) : 1 + rnd(255);
		s->y = i * lh + asc;
		s->fg = rnd(4);
		s->bg = rnd(4);
		if (what == OFFSETS)
			s->x = 32 + 16 * rnd(2) + i;
		else if (what == GRAYS) {
			s->x = 24 + i * 3;
			s->fg = i >> 2;
			s->bg = i & 3;
		} else {
			s->n = 20 + rnd(30);
			for (j = 0; j < s->n; j++)
				s->c[j] = ' ' + rnd(95);
			s->x = i & 1 ? W - 1 - rnd(100) : -1 - rnd(60);
		}
	}
	if (what == EDGES) {		/* over the top and the bottom */
		str[0].y = asc / 2;
		str[nstr - 1].y = H - 1;
		str[nstr - 1].x = 9;
	}
}

/* Draws one picture into target and compares it. */
static int
picture(const char *name, Drawable target, int image, int covered)
{
	static const char *kind[] = { "offsets", "grays", "edges" };
	static unsigned char got[W], text[W], box[W];
	XImage *gi, *ti, *bi = NULL;
	struct string *own;
	int i, x, y, want, bad = 0, what;

	for (what = OFFSETS; what <= EDGES; what++) {
		lay(what);
		XSetForeground(dpy, gc, BACK);
		XFillRectangle(dpy, target, gc, 0, 0, W, H);
		XSetForeground(dpy, one, 0);
		XFillRectangle(dpy, ink, one, 0, 0, W, H);
		XFillRectangle(dpy, around, one, 0, 0, W, H);
		for (i = 0; i < nstr; i++) {
			draw(target, gc, image, str[i].fg, str[i].bg, &str[i]);
			draw(ink, one, image, 1, 0, &str[i]);
			if (image)
				draw(around, one, image, 0, 1, &str[i]);
		}
		gi = get(target, W, H);
		ti = get(ink, W, H);
		if (image)
			bi = get(around, W, H);
		for (y = 0; y < H; y++) {
			/* The string whose lines these are, if any. */
			own = &str[0];
			for (i = 1; i < nstr; i++)
				if (y >= str[i].y - asc && y < str[i].y + desc)
					own = &str[i];
			unpack(gi, y, got);
			unpack(ti, y, text);
			if (image)
				unpack(bi, y, box);
			for (x = 0; x < W; x++) {
				if (covered && x >= cx && x < cx + cw && y >= cy && y < cy + ch)
					continue;
				want = text[x] ? own->fg : image && box[x] ? own->bg : BACK;
				if (got[x] != want && bad++ < 5)
					printf("%s %s: at %d,%d is %d, not %d (string at %d,%d, %d on %d)\n",
					    name, kind[what], x, y, got[x], want, own->x, own->y,
					    (int)own->fg, (int)own->bg);
			}
		}
		XDestroyImage(gi);
		XDestroyImage(ti);
		if (image)
			XDestroyImage(bi);
		printf("%-28s %-8s %s\n", name, kind[what], bad ? "DIFFERENT" : "ok");
		fflush(stdout);
		if (bad)
			break;
	}
	return (bad);
}

/* Nothing of the text may get into the window on top. */
static int
clean(void)
{
	static unsigned char got[W];
	XImage *im = XGetImage(dpy, cover, 0, 0, cw, ch, AllPlanes, ZPixmap);
	int x, y, bad = 0;

	for (y = 0; y < ch; y++) {
		unpack(im, y, got);
		for (x = 0; x < cw; x++)
			bad += got[x] != COVER;
	}
	XDestroyImage(im);
	if (bad)
		printf("covering window: %d pixels overwritten\n", bad);
	return (bad);
}

static Window
window(int x, int y, int w, int h, unsigned long pixel)
{
	XSetWindowAttributes a;
	XEvent e;
	Window n;

	a.override_redirect = True;
	a.background_pixel = pixel;
	a.event_mask = ExposureMask;
	n = XCreateWindow(dpy, DefaultRootWindow(dpy), x, y, w, h, 0, CopyFromParent,
	    InputOutput, CopyFromParent, CWOverrideRedirect | CWBackPixel | CWEventMask, &a);
	XMapRaised(dpy, n);
	XWindowEvent(dpy, n, ExposureMask, &e);
	return (n);
}

int
main(void)
{
	/*
	 * The card has the fixed fonts only; "cursor" is its font of unequal
	 * glyphs, which reach before their origin and beyond their advance.
	 */
	static const char *fonts[] = {
		"8x13", "6x13", "8x13bold", "cursor",
		"-adobe-helvetica-medium-r-normal--12-*-75-75-p-*-iso8859-1"
	};
	static const char *brief[] = { "8x13", "6x13", "8x13bold", "cursor", "helvetica" };
	char name[64];
	int i, image, depth, found = 0, bad = 0;

	if ((dpy = XOpenDisplay(NULL)) == NULL) {
		printf("XTEXT FAILED: no display\n");
		return (1);
	}
	depth = DefaultDepth(dpy, DefaultScreen(dpy));
	win = window(0, 0, W, H, BACK);
	two = XCreatePixmap(dpy, win, W, H, depth);
	ink = XCreatePixmap(dpy, win, W, H, 1);
	around = XCreatePixmap(dpy, win, W, H, 1);
	gc = XCreateGC(dpy, win, 0, NULL);
	one = XCreateGC(dpy, ink, 0, NULL);

	for (i = 0; i < 5 && !bad; i++) {
		if ((font = XLoadQueryFont(dpy, fonts[i])) == NULL) {
			printf("%s: no such font, left out\n", brief[i]);
			continue;
		}
		found++;
		XSetFont(dpy, gc, font->fid);
		XSetFont(dpy, one, font->fid);
		for (image = 1; image >= 0 && !bad; image--) {
			sprintf(name, "%s %s", brief[i], image ? "image" : "clear");
			bad = picture(name, win, image, 0);
			if (bad || (i != 0 && i != 3))
				continue;
			sprintf(name, "%s %s pixmap", brief[i], image ? "image" : "clear");
			bad = picture(name, two, image, 0);
			if (bad)
				continue;
			cover = window(cx, cy, cw, ch, COVER);
			sprintf(name, "%s %s covered", brief[i], image ? "image" : "clear");
			bad = picture(name, win, image, 1) + clean();
			XDestroyWindow(dpy, cover);
		}
		XFreeFont(dpy, font);
	}
	if (bad || found == 0) {
		printf("XTEXT FAILED\n");
		return (1);
	}
	printf("XTEXT PASSED (%d fonts, depth %d)\n", found, depth);
	XCloseDisplay(dpy);
	return (0);
}
