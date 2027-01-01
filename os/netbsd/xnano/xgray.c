/*
 * xgray: a night in four grays, and how long the server takes to draw it.
 * Behavior: docs/os/xdemo.md
 *
 * Core X requests, libX11 and libc only.  No floating point: the CPU has none.
 * All work is fixed; nothing depends on the clock.
 */
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <sys/time.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define W		1280
#define H		720

/* Work per scene; -quick does a quarter of each. */
#define SKY_PASSES	4	/* whole pictures sent */
#define PANEL_ROUNDS	12	/* desktops filled and covered with windows */
#define SCROLL_LINES	64	/* lines scrolled */
#define BALL_FRAMES	288
#define DRAG_STEPS	192
#define LINE_FRAMES	320

#define STRIP		32	/* rows generated and sent at once */
#define NSTRIP		((H + STRIP - 1) / STRIP)
#define HOLD_MS		2000	/* a look at each result */
#define TABLE_MS	20000

static Display *dpy;
static Window win;
static GC gc, txt;
static Visual *vis;
static int depth;
static unsigned long pix[4];		/* black, dark, light, white */
static XFontStruct *font, *bold;

static int quick, loop;
static volatile sig_atomic_t stop;

static void leave(void);

/* ---- small things ---- */

static unsigned long seed;

static int
rnd(int n)
{

	seed = (seed * 1103515245UL + 12345UL) & 0xffffffffUL;
	return ((int)((seed >> 16) & 0x7fff) * n >> 15);
}

static int
isqrt(long v)
{
	long r = 0, b = 1L << 30;

	while (b > v)
		b >>= 2;
	while (b != 0) {
		if (v >= r + b) {
			v -= r + b;
			r = (r >> 1) + b;
		} else
			r >>= 1;
		b >>= 2;
	}
	return ((int)r);
}

/* Sine of a/1024 turns, times 16384. */
static int
isin(int a)
{
	static const short q[65] = {
		0, 402, 804, 1205, 1606, 2006, 2404, 2801, 3196, 3590, 3981,
		4370, 4756, 5139, 5520, 5897, 6270, 6639, 7005, 7366, 7723,
		8076, 8423, 8765, 9102, 9434, 9760, 10080, 10394, 10702,
		11003, 11297, 11585, 11866, 12140, 12406, 12665, 12916, 13160,
		13395, 13623, 13842, 14053, 14256, 14449, 14635, 14811, 14978,
		15137, 15286, 15426, 15557, 15679, 15791, 15893, 15986, 16069,
		16143, 16207, 16261, 16305, 16340, 16364, 16379, 16384
	};
	int n, i, f, v;

	a &= 1023;
	n = a & 511;
	if (n > 256)
		n = 512 - n;
	i = n >> 2;
	f = n & 3;
	v = f ? q[i] + ((q[i + 1] - q[i]) * f >> 2) : q[i];
	return (a >= 512 ? -v : v);
}

/* The angle, -256..256, whose sine is s/16384. */
static int
iasin(long s)
{
	int lo = 0, hi = 256, m, neg = s < 0;

	if (neg)
		s = -s;
	while (lo < hi) {
		m = (lo + hi + 1) >> 1;
		if (isin(m) <= s)
			lo = m;
		else
			hi = m - 1;
	}
	return (neg ? -lo : lo);
}

static const unsigned char bayer[8][8] = {
	{  0, 32,  8, 40,  2, 34, 10, 42 }, { 48, 16, 56, 24, 50, 18, 58, 26 },
	{ 12, 44,  4, 36, 14, 46,  6, 38 }, { 60, 28, 52, 20, 62, 30, 54, 22 },
	{  3, 35, 11, 43,  1, 33,  9, 41 }, { 51, 19, 59, 27, 49, 17, 57, 25 },
	{ 15, 47,  7, 39, 13, 45,  5, 37 }, { 63, 31, 55, 23, 61, 29, 53, 21 }
};

/* A brightness 0..768 (black to white) as one of the four grays. */
static int
dither(int v, int x, int y)
{

	if (v <= 0)
		return (0);
	if (v >= 768)
		return (3);
	return ((v + bayer[y & 7][x & 7] * 4 + 2) >> 8);
}

static void *
alloc(size_t n)
{
	void *p = malloc(n);

	if (p == NULL) {
		fprintf(stderr, "xgray: out of memory\n");
		exit(1);
	}
	return (p);
}

/* ---- time ---- */

static unsigned long
now_ms(void)
{
	static long base;
	struct timeval tv;

	gettimeofday(&tv, NULL);
	if (base == 0)
		base = tv.tv_sec;
	return ((unsigned long)(tv.tv_sec - base) * 1000 + tv.tv_usec / 1000);
}

static unsigned long t0;

static void
t_start(void)
{

	XSync(dpy, False);
	t0 = now_ms();
}

static unsigned long
t_end(void)
{

	XSync(dpy, False);
	return (now_ms() - t0);
}

/* A key or SIGINT ends the program. */
static void
check(void)
{
	XEvent e;

	XEventsQueued(dpy, QueuedAfterReading);
	if (stop || XCheckTypedWindowEvent(dpy, win, KeyPress, &e))
		leave();
}

static void
hold(int ms)
{
	int i;

	XSync(dpy, False);
	for (i = 0; i < ms / 100; i++) {
		check();
		usleep(100000);
	}
}

/* ---- drawing helpers ---- */

static unsigned long pixels, requests;	/* of the scene running */

static void
color(int c)
{

	XSetForeground(dpy, gc, pix[c]);
}

static void
fill(Drawable d, int c, int x, int y, int w, int h)
{

	if (w <= 0 || h <= 0)
		return;
	color(c);
	XFillRectangle(dpy, d, gc, x, y, w, h);
	pixels += (unsigned long)w * h;
	requests++;
}

/* A raised edge two pixels wide, or a sunken one if light and dark are swapped. */
static void
bevel(Drawable d, int x, int y, int w, int h, int light, int dark)
{

	fill(d, light, x, y, w, 2);
	fill(d, light, x, y + 2, 2, h - 2);
	fill(d, dark, x + 2, y + h - 2, w - 2, 2);
	fill(d, dark, x + w - 2, y + 2, 2, h - 4);
}

static void
text(Drawable d, XFontStruct *f, int fg, int x, int y, const char *s)
{

	XSetFont(dpy, txt, f->fid);
	XSetForeground(dpy, txt, pix[fg]);
	XDrawString(dpy, d, txt, x, y, s, strlen(s));
}

static void
ctext(Drawable d, XFontStruct *f, int fg, int cx, int y, const char *s)
{

	text(d, f, fg, cx - XTextWidth(f, s, strlen(s)) / 2, y, s);
}

/* ---- images of gray levels ---- */

static XImage *
new_image(int w, int h)
{
	XImage *im = XCreateImage(dpy, vis, depth, ZPixmap, 0, NULL, w, h, 32, 0);

	if (im == NULL) {
		fprintf(stderr, "xgray: cannot create an image\n");
		exit(1);
	}
	/* The same layout on every host; Xlib converts if the server differs. */
	im->byte_order = MSBFirst;
	im->bitmap_bit_order = MSBFirst;
	XInitImage(im);
	im->data = alloc((size_t)im->bytes_per_line * h);
	memset(im->data, 0, (size_t)im->bytes_per_line * h);
	return (im);
}

/* Store a row of levels 0..3 at (x0, y). */
static void
put_row(XImage *im, int x0, int y, const unsigned char *lv, int n)
{
	unsigned char *p = (unsigned char *)im->data + y * im->bytes_per_line;
	int x;

	if (im->bits_per_pixel == 4 && (x0 & 1) == 0 && (n & 1) == 0) {
		unsigned char hi[4], lo[4];

		for (x = 0; x < 4; x++) {
			hi[x] = (pix[x] & 15) << 4;
			lo[x] = pix[x] & 15;
		}
		p += x0 >> 1;
		for (x = n >> 1; x > 0; x--, lv += 2)
			*p++ = hi[lv[0]] | lo[lv[1]];
	} else if (im->bits_per_pixel == 8) {
		unsigned char m[4];

		for (x = 0; x < 4; x++)
			m[x] = pix[x];
		p += x0;
		for (x = 0; x < n; x++)
			p[x] = m[lv[x]];
	} else
		for (x = 0; x < n; x++)
			XPutPixel(im, x0 + x, y, pix[lv[x]]);
}

/* ---- the night landscape ---- */

#define MOON_X		990
#define MOON_Y		158
#define MOON_R		64
#define HALO_R		210
#define NSTAR		420
#define FAR_TOP		300		/* nothing of the land is above */

static short far_y[W], snow_y[W], mid_y[W], near_y[W], drift_y[W];
static short crag[H];		/* how ragged the shadow of a peak is */
static struct { short x, y; unsigned char c, big; } star[NSTAR];
static short halo[(HALO_R * HALO_R >> 7) + 1];
static XImage *sky_im;
static Pixmap sky_pm;

/* Midpoint displacement between a[x0] and a[x1]. */
static void
ridge(short *a, int x0, int x1, int rough)
{
	int m = (x0 + x1) / 2;

	if (x1 - x0 < 2)
		return;
	a[m] = (a[x0] + a[x1]) / 2 + rnd(2 * rough + 1) - rough;
	ridge(a, x0, m, rough * 9 / 16);
	ridge(a, m, x1, rough * 9 / 16);
}

static void
skyline(short *a, const short *knot, int n, int rough)
{
	int i;

	for (i = 0; i < n; i++)
		a[knot[2 * i]] = knot[2 * i + 1];
	for (i = 0; i + 1 < n; i++)
		ridge(a, knot[2 * i], knot[2 * i + 2], rough);
}

/* A smooth line: a base and two sine waves. */
static void
wave(short *a, int base, int a1, int f1, int p1, int a2, int f2, int p2)
{
	int x;

	for (x = 0; x < W; x++)
		a[x] = base + (a1 * isin(x * f1 / 16 + p1) >> 14) +
		    (a2 * isin(x * f2 / 16 + p2) >> 14);
}

static const short fk[] = {		/* x, y of the far peaks and passes */
	0, 452, 130, 392, 250, 470, 420, 352, 545, 455, 650, 425,
	760, 500, 900, 440, 1040, 375, 1150, 450, 1279, 405
};

/* Is the far range at x on a slope that faces the moon? */
static int
lit(int x)
{
	int i;

	for (i = 0; i < (int)(sizeof(fk) / 4) - 2 && x >= fk[2 * i + 2]; i++)
		;
	return (fk[2 * i + 3] > fk[2 * i + 1]);
}

static void
land_init(void)
{
	static const short sk[] = {	/* the foot of the snow */
		0, 425, 160, 452, 300, 418, 470, 455, 640, 430, 800, 470,
		950, 420, 1100, 450, 1279, 428 };
	static const short mk[] = {
		0, 520, 180, 545, 330, 505, 520, 570, 700, 540, 860, 578,
		1010, 535, 1160, 560, 1279, 515
	};
	int i, x, y, d;

	seed = 1987;
	skyline(far_y, fk, sizeof(fk) / 4, 22);
	skyline(mid_y, mk, sizeof(mk) / 4, 12);
	wave(near_y, 622, 16, 11, 300, 7, 29, 100);
	wave(drift_y, 672, 13, 14, 760, 5, 41, 0);

	/* Snow lies on the high ground of the far range. */
	skyline(snow_y, sk, sizeof(sk) / 4, 24);
	crag[0] = 0;
	crag[H - 1] = 12;
	ridge(crag, 0, H - 1, 60);
	/* Forest on the middle range. */
	for (i = 0; i < 260; i++) {
		int cx = rnd(W), h, base, t, hw, k;

		if (((cx + 90) / 170 & 1) == 0 && rnd(4) != 0)
			continue;		/* clearings */
		h = 10 + rnd(20);
		base = mid_y[cx] + 7;
		for (t = 0; t < h; t++) {
			hw = t * 5 / 16 + (t % 5 > 2);
			for (k = -hw; k <= hw; k++)
				if (cx + k >= 0 && cx + k < W &&
				    base - h + t < mid_y[cx + k])
					mid_y[cx + k] = base - h + t;
		}
	}

	for (i = 0; i < NSTAR; i++) {
		x = rnd(W);
		y = rnd(430);
		if (rnd(430) < y - 120)
			y >>= 1;		/* fewer towards the horizon */
		d = (x - MOON_X) * (x - MOON_X) + (y - MOON_Y) * (y - MOON_Y);
		star[i].x = x;
		star[i].y = y;
		star[i].c = d < 140 * 140 ? 0 : rnd(3) == 0 ? 3 : 2;
		star[i].big = i % 23 == 0 && d > 190 * 190 && y > 6 && y < 300;
		if (star[i].big)
			star[i].c = 3;
	}

	/* The halo by distance squared, so that no pixel needs a root. */
	for (i = 0; i <= HALO_R * HALO_R >> 7; i++) {
		d = isqrt((long)i << 7);
		d = (HALO_R - (d < MOON_R ? MOON_R : d)) * 256 /
		    (HALO_R - MOON_R);
		halo[i] = d > 0 ? (int)((long)d * d * d >> 16) * 330 >> 8 : 0;
	}
}

static int
sky_v(int y)
{
	long v = (long)y * y / 500 * 560 / 500;

	return (v > 540 ? 540 : (int)v);
}

/* Brightness of the moon at (dx, dy) from its centre, or -1 outside. */
static int
moon_v(int dx, int dy)
{
	static const signed char crater[][3] = {	/* x, y, radius */
		{ -20, -22, 14 }, { 12, -8, 9 }, { -30, 12, 8 },
		{ -6, 24, 17 }, { 28, 22, 7 }, { 22, -34, 8 }, { 40, -6, 5 },
		{ -44, -12, 5 }, { -8, -46, 5 }, { 18, 44, 6 }, { 6, 8, 4 }
	};
	long z2 = (long)MOON_R * MOON_R - (long)dx * dx - (long)dy * dy;
	int i, l, v, z, cx, cy, r, q;

	if (z2 < 0)
		return (-1);
	z = isqrt(z2);
	l = (-150 * dx - 105 * dy + 177 * z) / MOON_R;	/* light, 256 = 1 */
	if (l < 0)
		l = 0;
	v = 250 + l * 11 / 4;
	for (i = 0; i < (int)(sizeof(crater) / 3); i++) {
		cx = dx - crater[i][0];
		cy = dy - crater[i][1];
		r = crater[i][2];
		q = cx * cx + cy * cy;
		if (q <= r * r)		/* floor: shaded near the lit side */
			v -= 95 + (cx + cy < -r / 2 ? 55 : 0) -
			    (cx + cy > r / 2 ? 45 : 0);
		else if (q <= (r + 2) * (r + 2))
			v += cx + cy < 0 ? 80 : -40;
	}
	/* A dim edge keeps the dark side round. */
	return (v < 190 ? 190 : v);
}

/* A row of one brightness. */
static void
flat_row(unsigned char *p, int v, int y)
{
	unsigned char m[8];
	int x;

	for (x = 0; x < 8; x++)
		m[x] = dither(v, x, y);
	for (x = 0; x < W; x += 8)
		memcpy(p + x, m, 8);
}

/* A horizontal run of one brightness. */
static void
span(unsigned char *s, int y0, int y, int x0, int x1, int v)
{
	int x;

	if (y < y0 || y >= y0 + STRIP || y >= H)
		return;
	if (x0 < 0)
		x0 = 0;
	if (x1 >= W)
		x1 = W - 1;
	for (x = x0; x <= x1; x++)
		s[(y - y0) * W + x] = dither(v, x, y);
}

static void
pine(unsigned char *s, int y0, int cx, int base, int h)
{
	int t, hw, tier = h / 5;

	if (base < y0 || base - h >= y0 + STRIP)
		return;
	for (t = 0; t < h; t++) {
		hw = t * h / 300 + t / 6 + (t % tier) * 2 / 3;
		span(s, y0, base - h + t, cx - hw, cx + hw, 0);
		/* the moon catches the right edge of each tier */
		if (h > 55 && hw > 5 && t % tier > tier / 3)
			span(s, y0, base - h + t, cx + hw - 1 -
			    (t % tier) * 3 / tier, cx + hw, 420);
	}
	for (t = 0; t < 6; t++)
		span(s, y0, base + t, cx - 2, cx + 2, 0);
	span(s, y0, base + 6, cx - h / 4, cx + h / 5, 180);
}

static void
cabin(unsigned char *s, int y0)
{
	int y, x = 318, base = 652;

	for (y = base - 30; y < base; y++)
		span(s, y0, y, x - 30, x + 30, 40);
	for (y = 0; y < 22; y++) {			/* roof under snow */
		span(s, y0, base - 52 + y, x - 2 - y * 17 / 10,
		    x + 2 + y * 17 / 10, y < 20 ? 590 : 0);
		if (y > 5 && y < 20)
			span(s, y0, base - 52 + y, x - y * 17 / 10 + 9,
			    x + y * 17 / 10 - 9, 100);
	}
	for (y = base - 55; y < base - 38; y++)		/* chimney */
		span(s, y0, y, x + 17, x + 24, 0);
	span(s, y0, base - 56, x + 15, x + 26, 520);
	for (y = base - 22; y < base - 9; y++) {	/* lit windows */
		int c = y == base - 16 ? 0 : 768;

		span(s, y0, y, x - 21, x - 16, c);
		span(s, y0, y, x - 14, x - 9, c);
		span(s, y0, y, x + 10, x + 15, c);
		span(s, y0, y, x + 17, x + 22, c);
	}
	for (y = base - 18; y < base; y++)		/* door */
		span(s, y0, y, x - 4, x + 3, y < base - 16 ? 450 : 0);
	for (y = 0; y < 9; y++)				/* light on the snow */
		span(s, y0, base + y, x - 26 - y, x - 4 - y, 640 - y * 20);
}

/* Smoke from the chimney, drifting to the right. */
static void
smoke(unsigned char *s, int y0)
{
	int i, y, x, cx, cy, r;

	for (i = 0; i < 6; i++) {
		cx = 340 + i * i * 2 + i * 3;
		cy = 590 - i * 13;
		r = 3 + i;
		for (y = cy - r / 2; y <= cy + r / 2; y++) {
			if (y < y0 || y >= y0 + STRIP)
				continue;
			x = isqrt((long)r * r - 4L * (y - cy) * (y - cy));
			for (x += cx; x >= 2 * cx - x && x >= cx - r; x--)
				if (bayer[y & 7][x & 7] < 44 - i * 6)
					s[(y - y0) * W + x] = 2;
		}
	}
}

/* Rows y0.. of the picture, as levels. */
static void
sky_strip(unsigned char *s, int y0)
{
	/* The ground's brightness by depth below each ridge. */
	unsigned char *p;
	unsigned char pat[8];
	int y, x, dx, dy, i, v, end, top, lim, y1;

	y1 = y0 + STRIP < H ? y0 + STRIP : H;

	for (y = y0; y < y1; y++)
		flat_row(s + (y - y0) * W, sky_v(y), y);

	/* The moon and its halo: the only pixels computed one by one. */
	for (y = y0; y < y1; y++) {
		dy = y - MOON_Y;
		if (dy < -HALO_R || dy > HALO_R)
			continue;
		p = s + (y - y0) * W;
		v = sky_v(y);
		for (x = MOON_X - HALO_R, dx = -HALO_R; dx <= HALO_R;
		    x++, dx++) {
			long q = (long)dx * dx + (long)dy * dy;
			int m;

			if (q > (long)HALO_R * HALO_R)
				continue;
			if (dy >= -MOON_R && dy <= MOON_R &&
			    q <= (long)MOON_R * MOON_R &&
			    (m = moon_v(dx, dy)) >= 0)
				p[x] = dither(m, x, y);
			else
				p[x] = dither(v + halo[q >> 7], x, y);
		}
	}

	for (i = 0; i < NSTAR; i++) {
		x = star[i].x;
		y = star[i].y;
		if (star[i].c == 0 || y < y0 - 3 || y >= y1 + 3)
			continue;
		if (y >= y0 && y < y1)
			s[(y - y0) * W + x] = star[i].c;
		if (star[i].big) {
			for (dy = -3; dy <= 3; dy++)
				if (y + dy >= y0 && y + dy < y1)
					s[(y + dy - y0) * W + x] =
					    dy < -1 || dy > 1 ? 2 : 3;
			if (y >= y0 && y < y1 && x > 3 && x < W - 4)
				for (dx = -3; dx <= 3; dx++)
					s[(y - y0) * W + x + dx] =
					    dx < -1 || dx > 1 ? 2 : 3;
		}
	}

	/* Far mountains: snow and rock, lit from the right, mist below. */
	for (y = y0 > FAR_TOP ? y0 : FAR_TOP; y < y1 && y < 600; y++) {
		v = y > 440 ? (y - 440) * 2 : 0;	/* mist */
		p = s + (y - y0) * W;
		for (x = 0; x < W; x++) {
			top = far_y[x];
			if (y < top || y >= mid_y[x])
				continue;
			/* The shadow of a crest slants away to the right. */
			i = x - (y - 352) / 2 - crag[y];
			if (i < 0)
				i = 0;
			/* tongues of snow run down the gullies */
			if (y < snow_y[x] && (y - top) * 3 < (478 - top) * 2)
				end = lit(i) ? 610 : 465;
			else
				end = 225 + v;
			if (y - top < 2)
				end = lit(x) ? 680 : 420;
			p[x] = dither(end, x, y);
		}
	}

	/* Middle range: dark forest. */
	for (y = y0 > 450 ? y0 : 450; y < y1; y++) {
		v = 70 + (y > 545 ? (y - 545) * 2 : 0);
		if (v > 190)
			v = 190;		/* mist over the snow */
		for (i = 0; i < 8; i++)
			pat[i] = dither(v, i, y);
		p = s + (y - y0) * W;
		for (x = 0; x < W; x++)
			if (y >= mid_y[x] && y < near_y[x])
				p[x] = pat[x & 7];
	}

	/* The snowfield in front, with a second drift. */
	for (y = y0 > 590 ? y0 : 590; y < y1; y++) {
		p = s + (y - y0) * W;
		for (x = 0; x < W; x++) {
			top = near_y[x];
			if (y < top)
				continue;
			lim = drift_y[x];
			if (y < lim) {
				i = y - top;
				v = 540 - i * 3 + (i < 8 ? (8 - i) * 20 : 0);
			} else {
				i = y - lim;
				v = 500 - i * 4 + (i < 10 ? (10 - i) * 14 : 0);
			}
			p[x] = dither(v < 300 ? 300 : v, x, y);
		}
	}

	{
		static const short tree[][3] = {	/* x, foot, height */
			{ 38, 700, 150 }, { 96, 668, 96 }, { 142, 690, 62 },
			{ 258, 644, 64 }, { 378, 648, 78 }, { 406, 640, 48 },
			{ 862, 636, 40 }, { 890, 642, 58 }, { 1118, 662, 82 },
			{ 1176, 700, 132 }, { 1240, 684, 176 }
		};

		for (i = 0; i < (int)(sizeof(tree) / sizeof(tree[0])); i++)
			pine(s, y0, tree[i][0], tree[i][1], tree[i][2]);
	}
	cabin(s, y0);
	smoke(s, y0);
}

/* The picture as an image, generated strip by strip. */
static void
sky_make(void)
{
	unsigned char *s;
	int y0, y;

	if (sky_im != NULL)
		return;
	XClearWindow(dpy, win);
	ctext(win, bold, 2, W / 2, H / 2, "painting the night ...");
	XFlush(dpy);
	land_init();
	sky_im = new_image(W, H);
	s = alloc((size_t)W * STRIP);
	for (y0 = 0; y0 < H; y0 += STRIP) {
		sky_strip(s, y0);
		for (y = y0; y < y0 + STRIP && y < H; y++)
			put_row(sky_im, 0, y, s + (y - y0) * W, W);
		check();
	}
	free(s);
}

static void
sky_send(Drawable d)
{
	int y;

	for (y = 0; y < H; y += STRIP) {
		XPutImage(dpy, d, gc, sky_im, 0, y, 0, y, W,
		    y + STRIP < H ? STRIP : H - y);
		XFlush(dpy);
	}
}

static int sky_kept;		/* the pixmap holds the picture */

static void
sky_keep(void)
{

	if (sky_kept)
		return;
	sky_make();
	sky_send(sky_pm);
	sky_kept = 1;
}

/* Brighten or dim the large stars: they twinkle from pass to pass. */
static void
twinkle(int pass)
{
	int i, k, x, y;

	for (i = 0, k = 0; i < NSTAR; i++) {
		if (!star[i].big)
			continue;
		x = star[i].x;
		y = star[i].y;
		if (((k++ + pass) & 1) != 0 && x > 3 && x < W - 4) {
			XPutPixel(sky_im, x - 3, y, pix[1]);
			XPutPixel(sky_im, x + 3, y, pix[1]);
			XPutPixel(sky_im, x, y - 3, pix[1]);
			XPutPixel(sky_im, x, y + 3, pix[1]);
		} else if (x > 3 && x < W - 4) {
			XPutPixel(sky_im, x - 3, y, pix[2]);
			XPutPixel(sky_im, x + 3, y, pix[2]);
			XPutPixel(sky_im, x, y - 3, pix[2]);
			XPutPixel(sky_im, x, y + 3, pix[2]);
		}
	}
}

/* ---- scenes ---- */

struct result {
	const char *name;
	unsigned long ops, ms, pixels;
	int done;
};

static int
amount(int n)
{

	return (quick ? n / 4 : n);
}

static void
restore_sky(void)
{

	sky_keep();
	XCopyArea(dpy, sky_pm, win, gc, 0, 0, W, H, 0, 0);
}

static unsigned long prep_t0;

/* Preparation is over: report it and start the clock. */
static void
begin(const char *name)
{

	XSync(dpy, False);
	printf("xgray %s: prepared in %lu ms\n", name, now_ms() - prep_t0);
	fflush(stdout);
	pixels = requests = 0;
	t_start();
}

static void
sky_scene(struct result *r)
{
	int i, n = amount(SKY_PASSES);
	unsigned long ms = 0;

	if (sky_im == NULL) {
		sky_make();
	}
	XSync(dpy, False);
	printf("xgray sky: prepared in %lu ms\n", now_ms() - prep_t0);
	for (i = 0; i < n; i++) {
		check();
		/* The last pass is always the same picture. */
		twinkle(n - 1 - i);
		t_start();
		sky_send(win);
		ms += t_end();
	}
	XCopyArea(dpy, win, sky_pm, gc, 0, 0, W, H, 0, 0);
	sky_kept = 1;
	r->ops = (unsigned long)n * NSTRIP;
	r->pixels = (unsigned long)n * W * H;
	r->ms = ms;
}

/* ---- panels ---- */

static void
frame(int x, int y, int w, int h, int c)
{

	fill(win, c, x, y, w, 1);
	fill(win, c, x, y + h - 1, w, 1);
	fill(win, c, x, y + 1, 1, h - 2);
	fill(win, c, x + w - 1, y + 1, 1, h - 2);
}

static void
button(int x, int y, int w, int h, int down)
{

	fill(win, down ? 3 : 2, x, y, w, h);
	bevel(win, x, y, w, h, down ? 0 : 3, down ? 3 : 0);
}

/* A paragraph: lines of words drawn as small bars. */
static void
words(int x, int y, int w, int h, int c)
{
	int i, j, len;

	for (j = 0; j * 11 + 5 <= h; j++) {
		int right = j % 7 == 6 ? w / 2 : w;

		for (i = j % 7 == 0 ? 18 : 0; i + 8 < right; i += len + 6) {
			len = 8 + ((i * 7 + j * 13 + w) % 29);
			if (i + len > right)
				len = right - i;
			fill(win, c, x + i, y + j * 11, len, 5);
		}
	}
}

/* The inside of a window, w by h at (x, y). */
static void
content(int x, int y, int w, int h, int kind)
{
	int i, j, k;

	switch (kind) {
	case 0:				/* a document with a scroller */
		fill(win, 1, x + 4, y + 4, 16, h - 8);
		button(x + 5, y + 16, 14, h / 3, 0);
		fill(win, 3, x + 24, y + 4, w - 28, h - 8);
		bevel(win, x + 24, y + 4, w - 28, h - 8, 0, 3);
		words(x + 38, y + 18, w - 60, h - 34, 1);
		break;
	case 1:				/* a chart */
		fill(win, 3, x + 8, y + 8, w - 16, h - 16);
		bevel(win, x + 8, y + 8, w - 16, h - 16, 0, 3);
		for (i = 1; i < 5; i++)
			fill(win, 2, x + 12, y + 8 + i * (h - 30) / 5,
			    w - 24, 1);
		for (i = 0; i < (w - 40) / 26; i++) {
			k = 24 + (isin(i * 97 + w) + 16384) * (h - 70) / 32768;
			fill(win, 0, x + 22 + i * 26, y + h - 18 - k, 18, k);
			fill(win, i & 1 ? 1 : 2, x + 24 + i * 26,
			    y + h - 16 - k, 14, k - 2);
		}
		fill(win, 0, x + 14, y + h - 18, w - 28, 2);
		break;
	case 2:				/* controls */
		for (j = 0; j < (h - 50) / 30; j++) {
			button(x + 18, y + 16 + j * 30, 14, 14, j == 1);
			if (j == 1)
				fill(win, 0, x + 22, y + 20 + j * 30, 6, 6);
			fill(win, 1, x + 40, y + 20 + j * 30,
			    40 + (j * 37 + w) % 60, 6);
			fill(win, 1, x + w / 2, y + 21 + j * 30, w / 2 - 24, 4);
			bevel(win, x + w / 2, y + 20 + j * 30, w / 2 - 24, 6,
			    0, 3);
			button(x + w / 2 + (j * 53) % (w / 2 - 48),
			    y + 14 + j * 30, 22, 18, 0);
		}
		button(x + w - 96, y + h - 32, 80, 22, 0);
		frame(x + w - 99, y + h - 35, 86, 28, 0);
		button(x + w - 190, y + h - 32, 80, 22, 0);
		fill(win, 0, x + w - 76, y + h - 24, 40, 5);
		fill(win, 0, x + w - 172, y + h - 24, 44, 5);
		break;
	case 3:				/* a calendar */
		k = (w - 16) / 7;
		for (j = 0; j < 5; j++)
			for (i = 0; i < 7; i++) {
				int cx = x + 8 + i * k;
				int cy = y + 22 + j * ((h - 30) / 5);
				int sel = j == 2 && i == 3;

				button(cx, cy, k - 2, (h - 30) / 5 - 2, sel);
				fill(win, i == 0 ? 1 : 0, cx + 7, cy + 6,
				    6 + (j * 7 + i) % 3 * 3, 5);
				if ((i + j * 3) % 5 == 1)
					fill(win, 1, cx + 7, cy + 16, k - 20, 3);
			}
		for (i = 0; i < 7; i++)
			fill(win, 0, x + 14 + i * k, y + 9, k / 3, 5);
		break;
	case 4:				/* a viewer: a shelf of icons */
		fill(win, 2, x + 4, y + 4, w - 8, 58);
		bevel(win, x + 4, y + 4, w - 8, 58, 0, 3);
		for (i = 0; i < (w - 24) / 70; i++) {
			fill(win, 0, x + 22 + i * 70, y + 14, 36, 30);
			fill(win, 3, x + 24 + i * 70, y + 20, 32, 22);
			fill(win, 1, x + 20 + i * 70, y + 50, 40, 4);
		}
		for (j = 0; j < 3; j++) {
			int cx = x + 4 + j * ((w - 8) / 3);
			int cw = (w - 8) / 3 - 4;

			fill(win, 3, cx, y + 68, cw, h - 74);
			bevel(win, cx, y + 68, cw, h - 74, 0, 3);
			for (i = 0; i < (h - 90) / 17; i++) {
				if (i == j + 1)
					fill(win, 2, cx + 4, y + 74 + i * 17,
					    cw - 8, 15);
				fill(win, 0, cx + 10, y + 79 + i * 17,
				    24 + (i * 31 + j * 47) % (cw - 50), 5);
			}
		}
		break;
	default:			/* the caller fills it */
		break;
	}
}

static void
window(int x, int y, int w, int h, const char *title, int kind, int key)
{

	fill(win, 0, x + 6, y + h, w, 5);		/* shadow */
	fill(win, 0, x + w, y + 6, 5, h - 6);
	fill(win, 2, x, y, w, h);
	frame(x, y, w, h, 0);
	fill(win, key ? 0 : 2, x + 1, y + 1, w - 2, 21);
	if (!key)
		bevel(win, x + 1, y + 1, w - 2, 21, 3, 1);
	fill(win, 0, x + 1, y + 22, w - 2, 1);
	button(x + 5, y + 4, 15, 15, 0);		/* miniaturize */
	fill(win, 0, x + 9, y + 8, 7, 6);
	button(x + w - 20, y + 4, 15, 15, 0);		/* close */
	fill(win, 0, x + w - 16, y + 11, 7, 2);
	fill(win, 0, x + w - 14, y + 8, 3, 8);
	ctext(win, bold, key ? 3 : 0, x + w / 2, y + 16, title);
	content(x + 2, y + 23, w - 4, h - 33, kind);
	fill(win, 0, x + 1, y + h - 10, w - 2, 1);	/* resize bar */
	fill(win, 3, x + 1, y + h - 9, w - 2, 1);
	fill(win, 0, x + 28, y + h - 9, 1, 8);
	fill(win, 0, x + w - 29, y + h - 9, 1, 8);
}

static void
menu(void)
{
	static const char *item[] = {
		"Info", "Edit", "Windows", "Services", "Hide", "Quit"
	};
	int i;

	fill(win, 0, 12, 12, 132, 24);
	ctext(win, bold, 3, 78, 29, "xgray");
	for (i = 0; i < 6; i++) {
		button(12, 36 + i * 22, 132, 22, 0);
		text(win, font, 0, 22, 51 + i * 22, item[i]);
		if (i < 4)
			fill(win, 0, 130, 44 + i * 22, 5, 5);
	}
	fill(win, 0, 12, 168, 132, 1);
}

static void
dock(void)
{
	int i, k, x = W - 66, y;

	for (i = 0; i < 6; i++) {
		y = 2 + i * 66;
		button(x, y, 64, 64, 0);
		switch (i) {
		case 0:				/* a cube */
			fill(win, 0, x + 16, y + 20, 30, 30);
			fill(win, 1, x + 22, y + 14, 30, 8);
			fill(win, 3, x + 18, y + 22, 26, 26);
			fill(win, 0, x + 26, y + 30, 10, 10);
			break;
		case 1:				/* a terminal */
			fill(win, 0, x + 12, y + 14, 40, 32);
			fill(win, 2, x + 17, y + 20, 18, 3);
			fill(win, 3, x + 17, y + 27, 8, 5);
			fill(win, 1, x + 20, y + 48, 24, 5);
			break;
		case 2:				/* a clock */
			fill(win, 3, x + 14, y + 14, 36, 36);
			frame(x + 14, y + 14, 36, 36, 0);
			fill(win, 0, x + 31, y + 20, 3, 14);
			fill(win, 0, x + 31, y + 32, 12, 3);
			break;
		case 3:				/* a folder */
			fill(win, 1, x + 12, y + 18, 18, 6);
			fill(win, 1, x + 12, y + 23, 40, 26);
			fill(win, 3, x + 14, y + 29, 36, 2);
			break;
		case 4:				/* a sheet */
			fill(win, 3, x + 18, y + 10, 28, 40);
			frame(x + 18, y + 10, 28, 40, 0);
			for (k = 0; k < 6; k++)
				fill(win, 1, x + 23, y + 17 + k * 5,
				    18 - (k % 3) * 3, 2);
			break;
		default:			/* a bin */
			fill(win, 0, x + 18, y + 18, 28, 4);
			fill(win, 1, x + 21, y + 24, 22, 28);
			for (k = 0; k < 3; k++)
				fill(win, 3, x + 25 + k * 6, y + 27, 2, 22);
			break;
		}
	}
}

/* One desktop: windows opening one over another. */
static void
desktop(int round, int last)
{
	static const struct {
		short x, y, w, h;
		const char *title;
		char kind;
	} table[] = {
		{ 190,  30, 420, 300, "Reference", 0 },
		{ 700,  24, 360, 240, "Preferences", 2 },
		{ 870, 190, 310, 290, "Calendar", 3 },
		{ 100, 250, 380, 270, "Load", 1 },
		{ 420, 100, 520, 340, "File Viewer", 4 },
		{ 760, 390, 420, 280, "Edit: xgray.c", 0 },
		{ 180, 420, 430, 270, "Inspector", 2 },
		{ 470, 300, 450, 310, "Memory: 8 MiB", 1 },
		{  60, 190, 310, 200, "Terminal", 0 }
	};
	int i, k, dx, dy;

	fill(win, 1, 0, 0, W, H);
	menu();
	dock();
	for (i = 0; i < 9; i++) {
		k = last ? i : (i + round * 4) % 9;
		dx = last ? 0 : ((round * 53 + i * 29) % 81) - 40;
		dy = last ? 0 : ((round * 31 + i * 17) % 41) - 18;
		if (last && i == 8) {
			/* the last one stays small and on top */
			window(36, 520, 270, 172, "Terminal", 0, 1);
		} else
			window(table[k].x + dx, table[k].y + dy, table[k].w,
			    table[k].h, table[k].title, table[k].kind,
			    i == (last ? 7 : 8));
		XFlush(dpy);
		check();
	}
}

static void
panels_scene(struct result *r)
{
	int i, n = amount(PANEL_ROUNDS);

	begin("panels");
	for (i = 0; i < n; i++)
		desktop(i, i == n - 1);
	r->ms = t_end();
	r->ops = requests;
	r->pixels = pixels;
}

/* ---- scroll ---- */

#define SX		320		/* the text panel */
#define SY		112
#define SW		640
#define SH		480
#define LH		15
#define ROWS		(SH / LH)
#define COLS		76

static const char *story[] = {
	"nano68k -- a 68030-class workstation, built by hand",
	"",
	"    CPU      68030 instruction set with MMU, no FPU",
	"    memory   8 MiB SDRAM, with a 4 KiB cache",
	"    picture  1280 x 720 at 60 Hz, two bits a pixel",
	"    disk     an SD card",
	"    system   NetBSD 1.6.2 and the X11R6 window system",
	"",
	"Copyright (c) 1996, 1997, 1998, 1999, 2000, 2001, 2002",
	"    The NetBSD Foundation, Inc.  All rights reserved.",
	"",
	"cpu0: MC68030, MMU, no FPU",
	"total memory = 8192 KB",
	"ld0 at mainbus0: SD card",
	"root on ld0a dumps on ld0b",
	"",
	"/* One step of the ball: a parabola, integers only. */",
	"static int",
	"height(int t, int period, int top)",
	"{",
	"",
	"        return (4 * top * t * (period - t) / (period * period));",
	"}",
	"",
	"Four grays are enough for a night sky, if the dots are well placed.",
	"An ordered dither of eight by eight gives sixty-four steps between",
	"two neighbours, and the eye does the rest.",
	"",
	"        The moon rose over the three ranges of hills,",
	"        the snow lay quiet under the pines,",
	"        and in the little house a window was still lit:",
	"        someone was watching the first pixels arrive.",
	"",
	"$ make && ./xgray -loop",
	""
};
#define STORY		((int)(sizeof(story) / sizeof(story[0])))

static void
story_line(int n, int row)
{
	char buf[COLS + 8];

	sprintf(buf, "%4d  %-70.70s", (n + 1) % 1000, story[n % STORY]);
	XDrawImageString(dpy, win, txt, SX + 16, SY + row * LH + 11, buf,
	    COLS);
	pixels += (unsigned long)COLS * font->max_bounds.width *
	    (font->ascent + font->descent);
}

static void
scroll_scene(struct result *r)
{
	int i, n = amount(SCROLL_LINES);

	restore_sky();
	/* A frame around the panel, with a title and a scroller. */
	window(SX - 26, SY - 30, SW + 32, SH + 46,
	    "Terminal -- /usr/share/nano68k/story", -1, 1);
	fill(win, 2, SX - 24, SY - 6, SW + 28, SH + 12);
	fill(win, 1, SX - 22, SY - 2, 16, SH + 4);
	button(SX - 21, SY + SH - 100, 14, 98, 0);
	bevel(win, SX - 2, SY - 2, SW + 4, SH + 4, 0, 3);
	fill(win, 3, SX, SY, SW, SH);
	XSetFont(dpy, txt, font->fid);
	XSetForeground(dpy, txt, pix[0]);
	XSetBackground(dpy, txt, pix[3]);
	for (i = 0; i < ROWS; i++)
		story_line(i, i);

	begin("scroll");
	for (i = 0; i < n; i++) {
		XCopyArea(dpy, win, win, gc, SX, SY + LH, SW, SH - LH, SX, SY);
		pixels += (unsigned long)SW * (SH - LH);
		story_line(ROWS + i, ROWS - 1);
		XFlush(dpy);
		if ((i & 7) == 7)
			check();
	}
	r->ms = t_end();
	r->ops = n;
	r->pixels = pixels;
}

/* ---- ball ---- */

#define BD		112		/* size of the ball's pixmaps */
#define BR		55
#define PHASES		8
#define BUFW		176
#define BUFH		176
#define FLOOR		674		/* where the ball meets the snow */
#define BOUNCE		48		/* frames from floor to floor */
#define JUMP		430
#define STEPX		7

static Pixmap ball_pm[PHASES], ball_mask, shadow_tile, buf_pm;
static GC mask_gc, shadow_gc;
static int ball_ready;

static void
ball_make(void)
{
	/* Each pixel: brightness and the angle around the axis. */
	short *light = alloc(BD * BD * sizeof(short));
	short *lon = alloc(BD * BD * sizeof(short));
	unsigned char *lat = alloc(BD * BD), row[BD];
	XImage *im = new_image(BD, BD);
	char *bits = alloc(BD / 8 * BD);
	int x, y, p, i;

	memset(bits, 0, BD / 8 * BD);
	for (y = 0; y < BD; y++)
		for (x = 0; x < BD; x++) {
			int dx = 2 * x - (BD - 1), dy = 2 * y - (BD - 1);
			long q = (long)BR * BR * 4 - (long)dx * dx -
			    (long)dy * dy;
			int z, u, v, l, s, hz, rr;

			i = y * BD + x;
			light[i] = -1;
			if (q < 0)
				continue;
			bits[y * (BD / 8) + (x >> 3)] |= 1 << (x & 7);
			z = isqrt(q);
			/* The axis leans by 22 degrees. */
			u = (dx * isin(256 + 64) - dy * isin(64)) / 16384;
			v = (dx * isin(64) + dy * isin(256 + 64)) / 16384;
			rr = isqrt((long)u * u + (long)z * z);
			lat[i] = (iasin((long)v * 16384 / (2 * BR)) + 512) / 128;
			s = rr == 0 ? 0 : iasin((long)u * 16384 / rr > 16384 ?
			    16384 : (long)u * 16384 / rr);
			lon[i] = s + 1024;
			/* Lambert from the moon's side, and a highlight. */
			l = (110 * dx - 150 * dy + 177 * z) / (2 * BR);
			if (l < 0)
				l = 0;
			hz = (52 * dx - 72 * dy + 238 * z) / (2 * BR);
			if (hz < 0)
				hz = 0;
			hz = hz * hz >> 8;
			hz = hz * hz >> 8;
			hz = hz * hz >> 8;
			light[i] = l + (hz > 150 ? (hz - 150) * 5 / 2 : 0) * 1;
			if (q < 4L * 2 * BR * 2)
				light[i] = -2;		/* outline */
		}
	for (p = 0; p < PHASES; p++) {
		for (y = 0; y < BD; y++) {
			for (x = 0; x < BD; x++) {
				int l, v, white;

				i = y * BD + x;
				l = light[i];
				if (l < 0) {
					row[x] = 0;
					continue;
				}
				white = (((lon[i] + p * 256 / PHASES) / 128) ^
				    lat[i]) & 1;
				v = white ? 300 + l * 2 : l * 3 / 4 - 10;
				row[x] = dither(v, x, y);
			}
			put_row(im, 0, y, row, BD);
		}
		ball_pm[p] = XCreatePixmap(dpy, win, BD, BD, depth);
		XPutImage(dpy, ball_pm[p], gc, im, 0, 0, 0, 0, BD, BD);
		check();
	}
	ball_mask = XCreateBitmapFromData(dpy, win, bits, BD, BD);
	XDestroyImage(im);
	free(bits);
	free(light);
	free(lon);
	free(lat);
}

static void
ball_init(void)
{
	static const char half[] = {
		0x77, 0xaa, 0xdd, 0xaa, 0x77, 0xaa, 0xdd, 0xaa
	};
	XGCValues v;

	if (ball_ready)
		return;
	ball_make();
	buf_pm = XCreatePixmap(dpy, win, BUFW, BUFH, depth);
	v.graphics_exposures = False;
	v.clip_mask = ball_mask;
	mask_gc = XCreateGC(dpy, win, GCGraphicsExposures | GCClipMask, &v);
	shadow_tile = XCreateBitmapFromData(dpy, win, half, 8, 8);
	v.foreground = pix[0];
	v.stipple = shadow_tile;
	v.fill_style = FillStippled;
	shadow_gc = XCreateGC(dpy, win, GCGraphicsExposures | GCForeground |
	    GCStipple | GCFillStyle, &v);
	ball_ready = 1;
}

struct box { int x, y, w, h; };

struct ball {
	int x, y, phase;
	struct box shadow;
};

static void
ball_at(int f, struct ball *b)
{
	int t = f % BOUNCE, span_x = W - BD - 48, x, h, w;

	x = (90 + f * STEPX) % (2 * span_x);
	b->x = 24 + (x < span_x ? x : 2 * span_x - x);
	h = 4 * JUMP * t * (BOUNCE - t) / (BOUNCE * BOUNCE);
	b->y = FLOOR - BD - h;
	b->phase = (x < span_x ? PHASES - 1 - f % PHASES : f % PHASES);
	w = 112 - h * 56 / JUMP;
	b->shadow.w = w;
	b->shadow.h = w / 5;
	/* the shadow falls away from the moon */
	b->shadow.x = b->x + BD / 2 - w / 2 - h / 12;
	b->shadow.y = FLOOR - 2 - b->shadow.h / 2;
}

static void
join(struct box *r, int x, int y, int w, int h)
{
	int x1 = r->x + r->w, y1 = r->y + r->h;

	if (x + w > x1)
		x1 = x + w;
	if (y + h > y1)
		y1 = y + h;
	if (x < r->x)
		r->x = x;
	if (y < r->y)
		r->y = y;
	r->w = x1 - r->x;
	r->h = y1 - r->y;
}

/* Build one rectangle of the scene off screen and show it. */
static void
compose(const struct box *r, const struct ball *b)
{

	XCopyArea(dpy, sky_pm, buf_pm, gc, r->x, r->y, r->w, r->h, 0, 0);
	XFillArc(dpy, buf_pm, shadow_gc, b->shadow.x - r->x,
	    b->shadow.y - r->y, b->shadow.w, b->shadow.h, 0, 360 * 64);
	XSetClipOrigin(dpy, mask_gc, b->x - r->x, b->y - r->y);
	XCopyArea(dpy, ball_pm[b->phase], buf_pm, mask_gc, 0, 0, BD, BD,
	    b->x - r->x, b->y - r->y);
	XCopyArea(dpy, buf_pm, win, gc, 0, 0, r->w, r->h, r->x, r->y);
	pixels += 2UL * r->w * r->h + (unsigned long)BR * BR * 22 / 7;
}

static void
ball_scene(struct result *r)
{
	int f, n = amount(BALL_FRAMES);
	struct ball b, old;
	struct box q;

	restore_sky();
	ball_init();
	begin("ball");
	ball_at(0, &old);
	for (f = 0; f < n; f++) {
		ball_at(f, &b);
		q = old.shadow;
		join(&q, b.shadow.x, b.shadow.y, b.shadow.w, b.shadow.h);
		compose(&q, &b);
		q.x = old.x;
		q.y = old.y;
		q.w = q.h = BD;
		join(&q, b.x, b.y, BD, BD);
		compose(&q, &b);
		XFlush(dpy);
		old = b;
		if ((f & 15) == 15)
			check();
	}
	r->ms = t_end();
	r->ops = n;
	r->pixels = pixels;
}

/* ---- drag ---- */

#define DW		400
#define DH		260
#define DSTEPX		7
#define DSTEPY		4

/* A triangle wave: where something bouncing between 0 and len is after d. */
static int
bounce(int d, int len)
{

	d %= 2 * len;
	return (d < len ? d : 2 * len - d);
}

static void
uncover(int x, int y, int w, int h)
{

	if (w <= 0 || h <= 0)
		return;
	XCopyArea(dpy, sky_pm, win, gc, x, y, w, h, x, y);
	pixels += (unsigned long)w * h;
}

static void
drag_scene(struct result *r)
{
	int i, n = amount(DRAG_STEPS), x, y, nx, ny, d;
	/* The window carries its shadow of five pixels along. */
	const int w = DW + 5, h = DH + 5;

	restore_sky();
	x = bounce(60, W - w);
	y = bounce(250, H - h);
	/* Draw the window on a plain ground, so that its corners move well. */
	{
		int gx, gy;

		window(x, y, DW, DH, "nano68k", 1, 1);
		for (gy = 0; gy < 6; gy++)
			for (gx = 0; gx < 6; gx++) {
				fill(win, 0, x + gx, y + DH + gy - 1, 1, 1);
				fill(win, 0, x + DW + gx - 1, y + gy, 1, 1);
			}
	}
	begin("drag");
	for (i = 1; i <= n; i++) {
		nx = bounce(60 + i * DSTEPX, W - w);
		ny = bounce(250 + i * DSTEPY, H - h);
		XCopyArea(dpy, win, win, gc, x, y, w, h, nx, ny);
		pixels += (unsigned long)w * h;
		d = nx - x;
		if (d > 0)
			uncover(x, y, d, h);
		else
			uncover(nx + w, y, -d, h);
		d = ny - y;
		if (d > 0)
			uncover(x, y, w, d);
		else
			uncover(x, ny + h, w, -d);
		XFlush(dpy);
		x = nx;
		y = ny;
		if ((i & 7) == 0)
			check();
	}
	r->ms = t_end();
	r->ops = n;
	r->pixels = pixels;
}

/* ---- lines ---- */

#define RIBBONS		3
#define NPT		3
#define TRAIL		36		/* frames a line lives */

static void
ribbon(int k, int t, XPoint *p)
{
	/* centre, reach and speed of each of the three ends */
	static const struct { short cx, cy, ax, ay, fx, fy, px, py; }
	e[RIBBONS][NPT] = {
		{ { 420, 300, 380, 270, 5, 7, 0, 100 },
		  { 540, 360, 420, 320, 8, 5, 300, 600 },
		  { 360, 420, 320, 270, 6, 9, 700, 200 } },
		{ { 880, 320, 370, 290, 7, 6, 500, 0 },
		  { 760, 400, 440, 280, 5, 8, 100, 400 },
		  { 940, 400, 310, 300, 9, 7, 900, 800 } },
		{ { 640, 360, 600, 330, 4, 6, 256, 0 },
		  { 640, 360, 540, 340, 6, 4, 768, 256 },
		  { 640, 360, 260, 190, 10, 8, 0, 512 } }
	};
	int i;

	for (i = 0; i < NPT; i++) {
		p[i].x = e[k][i].cx + (e[k][i].ax *
		    isin(t * e[k][i].fx / 3 + e[k][i].px) >> 14);
		p[i].y = e[k][i].cy + (e[k][i].ay *
		    isin(t * e[k][i].fy / 3 + e[k][i].py) >> 14);
	}
}

static void
ribbon_draw(int k, int t, int c)
{
	XPoint p[NPT];
	int i, dx, dy;

	ribbon(k, t, p);
	color(c);
	XDrawLines(dpy, win, gc, p, NPT, CoordModeOrigin);
	for (i = 1; i < NPT; i++) {
		dx = abs(p[i].x - p[i - 1].x);
		dy = abs(p[i].y - p[i - 1].y);
		pixels += (dx > dy ? dx : dy) + 1;
	}
	requests++;
}

static void
lines_scene(struct result *r)
{
	int f, k, c, age, n = amount(LINE_FRAMES);

	fill(win, 0, 0, 0, W, H);
	begin("lines");
	for (f = 0; f < n; f++) {
		/* all old lines first, so that newer ones stay whole */
		for (age = TRAIL, c = 0; c < 4; c++, age -= TRAIL / 3)
			for (k = 0; k < RIBBONS; k++)
				if (f >= age)
					ribbon_draw(k, (f - age) * 4, c);
		XFlush(dpy);
		if ((f & 15) == 15)
			check();
	}
	r->ms = t_end();
	r->ops = requests;
	r->pixels = pixels;

	/* Untimed: draw what is alive once more, without the erased gaps. */
	fill(win, 0, 0, 0, W, H);
	for (age = TRAIL - 1; age >= 0; age--)
		for (k = 0; k < RIBBONS; k++)
			if (n - 1 >= age)
				ribbon_draw(k, (n - 1 - age) * 4,
				    3 - age * 3 / TRAIL);
}

/* ---- the table ---- */

static const struct scene {
	const char *name, *what;
	void (*run)(struct result *);
} scene[] = {
	{ "sky", "XPutImage", sky_scene },
	{ "panels", "XFillRectangle", panels_scene },
	{ "scroll", "XCopyArea, XDrawImageString", scroll_scene },
	{ "ball", "pixmap copies with a mask", ball_scene },
	{ "drag", "overlapping XCopyArea", drag_scene },
	{ "lines", "XDrawLines", lines_scene }
};
#define NSCENE		((int)(sizeof(scene) / sizeof(scene[0])))

static void
fmt_op(char *s, const struct result *r)
{
	unsigned long v = r->ops ? (r->ms * 100 + r->ops / 2) / r->ops : 0;

	sprintf(s, "%lu.%02lu", v / 100, v % 100);
}

static unsigned long
kpx(const struct result *r)
{

	return (r->pixels / (r->ms ? r->ms : 1));
}

static void
table(const struct result *res)
{
	const int x = 240, y = 150, w = 800, h = 378;
	char s[32], line[120];
	int i, ly, n = 0;

	restore_sky();
	window(x, y, w, h, "xgray -- gray demo and drawing benchmark", -1, 1);
	fill(win, 3, x + 14, y + 36, w - 28, h - 58);
	bevel(win, x + 14, y + 36, w - 28, h - 58, 0, 3);
	sprintf(line, "%-8s%-30s%11s%10s%12s%10s", "scene", "drawn with",
	    "operations", "time ms", "ms/op", "kpixel/s");
	text(win, bold, 0, x + 80, y + 70, line);
	fill(win, 0, x + 40, y + 80, w - 80, 2);
	for (i = 0; i < NSCENE; i++) {
		if (!res[i].done)
			continue;
		ly = y + 108 + n++ * 32;
		if (n & 1)
			fill(win, 2, x + 30, ly - 20, w - 60, 30);
		XSetFont(dpy, txt, font->fid);
		XSetForeground(dpy, txt, pix[0]);
		fmt_op(s, &res[i]);
		sprintf(line, "%-8s%-30s%11lu%10lu%12s%10lu", res[i].name,
		    scene[i].what, res[i].ops, res[i].ms, s, kpx(&res[i]));
		XDrawString(dpy, win, txt, x + 80, ly, line, strlen(line));
	}
	fill(win, 0, x + 40, y + h - 62, w - 80, 1);
	ctext(win, font, 1, x + w / 2, y + h - 36,
	    "nano68k: 68030-class CPU, no FPU, 1280 x 720 in four grays");
}

/* ---- setting up ---- */

static void
leave(void)
{

	XCloseDisplay(dpy);
	exit(0);
}

static void
interrupted(int sig)
{

	stop = 1;
}

static int
x_error(Display *d, XErrorEvent *e)
{
	char s[80];

	XGetErrorText(d, e->error_code, s, sizeof(s));
	fprintf(stderr, "xgray: X error: %s (request %d)\n", s,
	    e->request_code);
	exit(1);
	return (0);
}

static XFontStruct *
load_font(const char *name)
{
	XFontStruct *f = XLoadQueryFont(dpy, name);

	if (f == NULL)
		f = XLoadQueryFont(dpy, "fixed");
	if (f == NULL) {
		fprintf(stderr, "xgray: no font \"fixed\"\n");
		exit(1);
	}
	return (f);
}

static void
open_window(void)
{
	static const char none[8];
	XSetWindowAttributes a;
	XWindowAttributes root;
	XGCValues v;
	XColor c;
	XEvent e;
	Pixmap blank;
	int i, s;

	dpy = XOpenDisplay(NULL);
	if (dpy == NULL) {
		fprintf(stderr, "xgray: no display\n");
		exit(1);
	}
	XSetErrorHandler(x_error);
	s = DefaultScreen(dpy);
	vis = DefaultVisual(dpy, s);
	depth = DefaultDepth(dpy, s);
	for (i = 0; i < 4; i++) {
		c.red = c.green = c.blue = i * 0x5555;
		c.flags = DoRed | DoGreen | DoBlue;
		if (!XAllocColor(dpy, DefaultColormap(dpy, s), &c)) {
			fprintf(stderr, "xgray: cannot allocate four grays\n");
			exit(1);
		}
		pix[i] = c.pixel;
	}
	XGetWindowAttributes(dpy, RootWindow(dpy, s), &root);
	blank = XCreateBitmapFromData(dpy, root.root, none, 8, 8);
	c.red = c.green = c.blue = 0;
	a.cursor = XCreatePixmapCursor(dpy, blank, blank, &c, &c, 0, 0);
	a.override_redirect = True;
	a.background_pixel = pix[0];
	a.event_mask = ExposureMask | KeyPressMask;
	win = XCreateWindow(dpy, root.root, (root.width - W) / 2,
	    (root.height - H) / 2, W, H, 0, CopyFromParent, InputOutput,
	    CopyFromParent, CWOverrideRedirect | CWBackPixel | CWEventMask |
	    CWCursor, &a);
	XMapRaised(dpy, win);
	do
		XNextEvent(dpy, &e);
	while (e.type != Expose || e.xexpose.count != 0);
	XSetInputFocus(dpy, win, RevertToPointerRoot, CurrentTime);
	v.graphics_exposures = False;
	gc = XCreateGC(dpy, win, GCGraphicsExposures, &v);
	txt = XCreateGC(dpy, win, GCGraphicsExposures, &v);
	font = load_font("8x13");
	bold = load_font("8x13bold");
	XSetFont(dpy, gc, font->fid);
	sky_pm = XCreatePixmap(dpy, win, W, H, depth);
}

static void
usage(void)
{

	fprintf(stderr, "usage: xgray [-loop] [-quick] "
	    "[-only sky|panels|scroll|ball|drag|lines]\n");
	exit(1);
}

int
main(int argc, char **argv)
{
	struct result res[NSCENE];
	const char *only = NULL;
	char s[32];
	int i;

	for (i = 1; i < argc; i++)
		if (strcmp(argv[i], "-loop") == 0)
			loop = 1;
		else if (strcmp(argv[i], "-quick") == 0)
			quick = 1;
		else if (strcmp(argv[i], "-only") == 0 && i + 1 < argc)
			only = argv[++i];
		else
			usage();
	if (only != NULL) {
		for (i = 0; i < NSCENE; i++)
			if (strcmp(only, scene[i].name) == 0)
				break;
		if (i == NSCENE)
			usage();
	}
	signal(SIGINT, interrupted);
	open_window();

	do {
		memset(res, 0, sizeof(res));
		for (i = 0; i < NSCENE; i++) {
			if (only != NULL && strcmp(only, scene[i].name) != 0)
				continue;
			check();
			prep_t0 = now_ms();
			res[i].name = scene[i].name;
			scene[i].run(&res[i]);
			res[i].done = 1;
			fmt_op(s, &res[i]);
			printf("xgray %s: %lu operations, %lu ms, "
			    "%s ms per operation, %lu kilopixels per second\n",
			    res[i].name, res[i].ops, res[i].ms, s,
			    kpx(&res[i]));
			fflush(stdout);
			hold(HOLD_MS);
		}
		table(res);
		printf("xgray: done\n");
		fflush(stdout);
		hold(TABLE_MS);
	} while (loop);
	leave();
	return (0);
}
