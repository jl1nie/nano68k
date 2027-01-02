/*
 * xpicture: draw the picture that scripts/check-xpicture.py computes, print "drawn" and wait.
 * The same steps with the same numbers are in that script; change both together.
 * The size is that of the screen, 1280x720 or 720x1280.
 */
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

static unsigned int state = 1;
static int W, H;

static unsigned int
next(void)
{

	return (state = state * 1103515245 + 12345) >> 16 & 0x7fff;
}

/* How many pixels of the window at 37+dx,H-140+dy differ from the image. */
static int
differ(Display *d, Window win, XImage *im, int dx, int dy, int w, int h)
{
	XImage *got = XGetImage(d, win, 37 + dx, H - 140 + dy, w, h, AllPlanes, ZPixmap);
	int x, y, n = 0;

	for (y = 0; y < h; y++)
		for (x = 0; x < w; x++)
			n += XGetPixel(got, x, y) != XGetPixel(im, x + dx, y + dy);
	XDestroyImage(got);
	return (n);
}

int
main(void)
{
	Display *d = XOpenDisplay(NULL);
	XSetWindowAttributes a;
	XWindowAttributes w;
	XGCValues v;
	XColor black = { 0 };
	XEvent e;
	XImage *im;
	Window win;
	Pixmap tile, stipple;
	GC gc, one;
	int i, x, y, m;

	if (d == NULL) {
		fprintf(stderr, "xpicture: no display\n");
		return (1);
	}
	XGetWindowAttributes(d, DefaultRootWindow(d), &w);
	W = w.width;
	H = w.height;
	m = (1 << w.depth) - 1;
	stipple = XCreatePixmap(d, w.root, 8, 8, 1);
	one = XCreateGC(d, stipple, 0, NULL);
	XFillRectangle(d, stipple, one, 0, 0, 8, 8);		/* clear: foreground is 0 */
	a.cursor = XCreatePixmapCursor(d, stipple, stipple, &black, &black, 0, 0);
	XSetForeground(d, one, 1);
	for (y = 0; y < 8; y++)
		for (x = 0; x < 8; x++)
			if ((x * x + 3 * y) % 5 < 2)
				XDrawPoint(d, stipple, one, x, y);
	a.override_redirect = True;
	a.background_pixel = 0;
	a.event_mask = ExposureMask;
	win = XCreateWindow(d, w.root, 0, 0, w.width, w.height, 0, CopyFromParent,
	    InputOutput, CopyFromParent,
	    CWOverrideRedirect | CWBackPixel | CWEventMask | CWCursor, &a);
	XMapRaised(d, win);
	do
		XNextEvent(d, &e);
	while (e.type != Expose || e.xexpose.count != 0);
	v.graphics_exposures = False;
	gc = XCreateGC(d, win, GCGraphicsExposures, &v);

	for (i = 0; i < 60; i++) {				/* rectangles */
		XSetForeground(d, gc, i & m);
		XSetFunction(d, gc, i % 3 == 2 ? GXxor : GXcopy);
		XFillRectangle(d, win, gc, i * 97 % (W - 180) + i % 7, i * 61 % (H - 160),
		    30 + i * 5, 20 + i * 3);
	}
	XSetFunction(d, gc, GXcopy);
	im = XCreateImage(d, w.visual, w.depth, ZPixmap, 0, NULL, 203, 101, 32, 0);
	im->data = malloc(im->bytes_per_line * im->height);
	for (y = 0; y < 101; y++)				/* image */
		for (x = 0; x < 203; x++)
			XPutPixel(im, x, y, next() & m);
	XPutImage(d, win, gc, im, 0, 0, 37, H - 140, 203, 101);
	printf("read back: %d wrong\n", differ(d, win, im, 0, 0, 203, 101) +
	    differ(d, win, im, 1, 3, 17, 9) + differ(d, win, im, 30, 50, 1, 2));
	fflush(stdout);
	XCopyArea(d, win, win, gc, 30, H - 150, 300, 110, 47, H - 137);	/* overlapping copy */
	XCopyArea(d, win, win, gc, 100, 100, 501, 303, 93, 90);

	tile = XCreatePixmap(d, win, 8, 8, w.depth);
	for (y = 0; y < 8; y++)
		for (x = 0; x < 8; x++) {
			XSetForeground(d, gc, (x * y + x) & m);
			XDrawPoint(d, tile, gc, x, y);
		}
	XSetTile(d, gc, tile);
	XSetTSOrigin(d, gc, 3, 5);
	XSetFillStyle(d, gc, FillTiled);
	XFillRectangle(d, win, gc, W - 579, H - 120, 333, 77);
	XSetForeground(d, gc, m);
	XSetBackground(d, gc, 0);
	XSetStipple(d, gc, stipple);
	XSetFillStyle(d, gc, FillOpaqueStippled);
	XFillRectangle(d, win, gc, W - 230, H - 130, 201, 99);
	XSetFillStyle(d, gc, FillStippled);
	XFillRectangle(d, win, gc, 5, 7, 333, 55);
	XSetFillStyle(d, gc, FillSolid);

	for (i = 0; i < 40; i++) {				/* lines */
		XSetForeground(d, gc, (i + 1) & m);
		XDrawLine(d, win, gc, 11 + i, 400 + i * 3, 900 + i * 7, 400 + i * 3);
		XDrawLine(d, win, gc, 500 + i * 5, 20 + i, 500 + i * 5, H - 20 - i);
		XDrawLine(d, win, gc, W - 480 + i * 4, 50, W - 180 + i * 4, 350);
	}
	for (i = 0; i < 500; i++) {				/* points */
		XSetForeground(d, gc, next() & m);
		x = next() % W;
		XDrawPoint(d, win, gc, x, next() % H);
	}
	XSync(d, False);
	printf("drawn with depth %d\n", w.depth);
	fflush(stdout);
	for (;;)
		pause();
}
