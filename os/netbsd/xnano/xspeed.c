/*
 * xspeed: time of single X requests, to see where a scene of xgray spends it. One line of output per request.
 * Every figure contains sending the request; "nothing" is that alone. docs/os/xserver.md
 */
#include <sys/time.h>
#include <stdio.h>
#include <X11/Xlib.h>

#define COLS	76

static Display *d;
static Window w;
static GC g;
static int high;
static char text[COLS + 1];

static void
nothing(int i)
{

	XNoOp(d);
}

static void
copy(int i)
{

	XCopyArea(d, w, w, g, 48, 415, 640, 465, 48, 400);
}

static void
image(int i)
{

	XDrawImageString(d, w, g, 64, 411 + i % 32 * 15, text, COLS);
}

static void
image3(int i)
{

	XDrawImageString(d, w, g, 67, 411 + i % 32 * 15, text, COLS);
}

static void
clear(int i)
{

	XDrawString(d, w, g, 64, 411 + i % 32 * 15, text, COLS);
}

static void
single(int i)
{

	XDrawImageString(d, w, g, 64 + i % COLS * 8, 411 + i % 32 * 15, text + i % COLS, 1);
}

static void
fill(int i)
{

	XFillRectangle(d, w, g, 64, 400 + i % 32 * 15, 608, 13);
}

static void
run(const char *name, void (*f)(int), int n)
{
	struct timeval a, b;
	long us;
	int i;

	XSync(d, False);
	gettimeofday(&a, NULL);
	for (i = 0; i < n; i++) {
		(*f)(i);
		XFlush(d);
	}
	XSync(d, False);
	gettimeofday(&b, NULL);
	us = (b.tv_sec - a.tv_sec) * 1000000 + b.tv_usec - a.tv_usec;
	printf("xspeed %-28s %6ld us\n", name, us / n);
	fflush(stdout);
}

int
main(int argc, char **argv)
{
	static const char *fonts[] = { "8x13", "6x13", NULL };
	XSetWindowAttributes a;
	char name[40];
	int i, s;

	if ((d = XOpenDisplay(NULL)) == NULL) {
		fprintf(stderr, "xspeed: no display\n");
		return (1);
	}
	s = DefaultScreen(d);
	high = DisplayHeight(d, s);
	if (high < 880)
		fprintf(stderr, "xspeed: made for portrait, parts are outside the screen\n");
	a.override_redirect = True;
	a.background_pixel = WhitePixel(d, s);
	w = XCreateWindow(d, RootWindow(d, s), 0, 0, DisplayWidth(d, s), high, 0, CopyFromParent, InputOutput,
	    CopyFromParent, CWOverrideRedirect | CWBackPixel, &a);
	XMapRaised(d, w);
	g = XCreateGC(d, w, 0, NULL);
	XSetGraphicsExposures(d, g, False);
	XSetForeground(d, g, BlackPixel(d, s));
	XSetBackground(d, g, WhitePixel(d, s));
	for (i = 0; i < COLS; i++)
		text[i] = '!' + i;
	run("nothing", nothing, 200);
	run("copy 640x465", copy, 50);
	run("fill 608x13", fill, 200);
	for (i = 0; fonts[i] != NULL; i++) {
		XFontStruct *f = XLoadQueryFont(d, fonts[i]);

		if (f == NULL)
			continue;
		XSetFont(d, g, f->fid);
		sprintf(name, "%s image string, 76", fonts[i]);
		run(name, image, 64);
		sprintf(name, "%s the same from x+3", fonts[i]);
		run(name, image3, 64);
		sprintf(name, "%s string, 76", fonts[i]);
		run(name, clear, 64);
		sprintf(name, "%s image string, 1", fonts[i]);
		run(name, single, 200);
	}
	XCloseDisplay(d);
	return (0);
}
