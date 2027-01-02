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

/* Landscape, or portrait on a screen that is higher than wide (docs/os/portrait.md). */
#define MAXW		1280
#define MAXH		1280
static int W = 1280, H = 720, tall;

/* Work per scene; -quick does a quarter of each. */
#define SKY_PASSES	4	/* whole pictures sent */
#define PANEL_ROUNDS	12	/* desktops filled and covered with windows */
#define SCROLL_LINES	64	/* lines scrolled */
#define ENDLESS_LINES	1024	/* between two measurements with -loop -only */
#define BALL_FRAMES	288
#define DRAG_STEPS	192
#define LINE_FRAMES	320

#define STRIP		32	/* rows generated at once */
/* A whole picture is sent in NSTRIP pieces, as large in both directions. */
#define NSTRIP		23
#define STRIPY(i)	((i) < NSTRIP ? (int)((long)(i) * H * 2 / 45) : H)
#define HOLD_MS		2000	/* a look at each result */
#define TABLE_MS	20000

static Display *dpy;
static Window win;
static GC gc, txt;
static Visual *vis;
static int depth;
static unsigned long pix[4];		/* black, dark, light, white */
static XFontStruct *font, *bold;

static int quick, loop, endless;	/* endless: one scene, over and over */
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
static __inline int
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

#define MAXSTAR		800
#define MAXHALO		300

/* Where things are in the night; one for each shape of the screen. */
struct land {
	short moon_x, moon_y, moon_r, halo_r;
	short nstar, star_h, star_thin, star_big;
	/* Far range: nothing above top, ridge lines, the lowest row. */
	short far_top, crest, snow_end, far_end, mist;
	short mid_top, mid_mist, mid_trees;
	short near_top, cabin_x, cabin_base;
	const short *far, *snow, *mid;	/* x, y pairs */
	short nfar, nsnow, nmid;
	short near[7], drift[7];	/* the arguments of wave() */
	const short (*tree)[3];		/* x, foot, height */
	short ntree;
};
#define N(a)		(sizeof(a) / sizeof((a)[0]))

static const short fk[] = {		/* x, y of the far peaks and passes */
	0, 452, 130, 392, 250, 470, 420, 352, 545, 455, 650, 425,
	760, 500, 900, 440, 1040, 375, 1150, 450, 1279, 405
};
static const short sk[] = {		/* the foot of the snow */
	0, 425, 160, 452, 300, 418, 470, 455, 640, 430, 800, 470,
	950, 420, 1100, 450, 1279, 428 };
static const short mk[] = {
	0, 520, 180, 545, 330, 505, 520, 570, 700, 540, 860, 578,
	1010, 535, 1160, 560, 1279, 515
};
static const short trees[][3] = {
	{ 38, 700, 150 }, { 96, 668, 96 }, { 142, 690, 62 },
	{ 258, 644, 64 }, { 378, 648, 78 }, { 406, 640, 48 },
	{ 862, 636, 40 }, { 890, 642, 58 }, { 1118, 662, 82 },
	{ 1176, 700, 132 }, { 1240, 684, 176 }
};

/* Portrait: one high summit, and more room above and in front. */
static const short fk_t[] = {
	0, 925, 95, 822, 165, 885, 318, 668, 430, 838, 505, 790,
	585, 905, 648, 815, 719, 862
};
static const short sk_t[] = {
	0, 892, 110, 918, 220, 872, 330, 905, 430, 875, 540, 925,
	630, 888, 719, 912
};
static const short mk_t[] = {
	0, 948, 100, 985, 205, 962, 340, 1042, 455, 995, 560, 1040,
	645, 978, 719, 958
};
static const short trees_t[][3] = {
	{ 392, 1106, 50 }, { 420, 1114, 74 }, { 452, 1108, 44 },
	{ 128, 1132, 92 }, { 166, 1122, 60 }, { 560, 1116, 38 },
	{ 582, 1122, 56 }, { 112, 1192, 100 }, { 622, 1190, 96 },
	{ 30, 1250, 178 }, { 690, 1256, 190 }
};

static const struct land wide = {
	990, 158, 64, 210,
	420, 430, 120, 300,
	300, 352, 478, 600, 440,
	450, 545, 260,
	590, 318, 652,
	fk, sk, mk, N(fk) / 2, N(sk) / 2, N(mk) / 2,
	{ 622, 16, 11, 300, 7, 29, 100 }, { 672, 13, 14, 760, 5, 41, 0 },
	trees, N(trees)
}, high = {
	528, 218, 84, 290,
	560, 860, 330, 640,
	640, 668, 945, 1070, 895,
	920, 1012, 170,
	1060, 262, 1128,
	fk_t, sk_t, mk_t, N(fk_t) / 2, N(sk_t) / 2, N(mk_t) / 2,
	{ 1098, 18, 19, 380, 8, 47, 100 }, { 1182, 20, 23, 700, 7, 61, 0 },
	trees_t, N(trees_t)
};
static const struct land *L = &wide;

static short far_y[MAXW], snow_y[MAXW], mid_y[MAXW], near_y[MAXW], drift_y[MAXW];
static unsigned char lit_x[MAXW], lit_set;
static short crag[MAXH];	/* how ragged the shadow of a peak is */
static struct { short x, y; unsigned char c, big; } star[MAXSTAR];
static int nstar;
static short halo[(MAXHALO * MAXHALO >> 7) + 1];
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

/* Is the far range at x on a slope that faces the moon? */
static int
lit(int x)
{
	const short *k = L->far;
	int i;

	for (i = 0; i < L->nfar - 2 && x >= k[2 * i + 2]; i++)
		;
	return (k[2 * i + 3] > k[2 * i + 1]);
}

/* The middle of the Milky Way, seen only in the high sky of portrait. */
static __inline int
band_y(int x)
{

	return (90 + x * 7 / 8);
}

static void
land_init(void)
{
	const short *w;
	int i, x, y, d;

	seed = 1987;
	skyline(far_y, L->far, L->nfar, 22);
	skyline(mid_y, L->mid, L->nmid, 12);
	w = L->near;
	wave(near_y, w[0], w[1], w[2], w[3], w[4], w[5], w[6]);
	w = L->drift;
	wave(drift_y, w[0], w[1], w[2], w[3], w[4], w[5], w[6]);

	/* Snow lies on the high ground of the far range. */
	skyline(snow_y, L->snow, L->nsnow, 24);
	crag[0] = 0;
	crag[H - 1] = 12;
	ridge(crag, 0, H - 1, 60);
	/* Forest on the middle range. */
	for (i = 0; i < L->mid_trees; i++) {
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

	nstar = L->nstar;
	for (i = 0; i < nstar; i++) {
		int moon = L->moon_r * 140 / 64, big = L->moon_r * 190 / 64;

		x = rnd(W);
		y = rnd(L->star_h);
		if (rnd(L->star_h) < y - L->star_thin)
			y >>= 1;		/* fewer towards the horizon */
		d = (x - L->moon_x) * (x - L->moon_x) +
		    (y - L->moon_y) * (y - L->moon_y);
		star[i].x = x;
		star[i].y = y;
		star[i].c = d < moon * moon ? 0 : rnd(3) == 0 ? 3 : 2;
		star[i].big = i % 23 == 0 && d > big * big && y > 6 &&
		    y < L->star_big;
		if (star[i].big)
			star[i].c = 3;
	}
	/* The faint stars of the Milky Way, thickest in its middle. */
	for (; tall && nstar < MAXSTAR; nstar++) {
		x = rnd(W);
		star[nstar].x = x;
		star[nstar].y = band_y(x) + rnd(70) + rnd(70) - 70;
		star[nstar].c = rnd(5) == 0 ? 3 : 2;
		star[nstar].big = 0;
	}

	/* The halo by distance squared, so that no pixel needs a root. */
	for (i = 0; i <= L->halo_r * L->halo_r >> 7; i++) {
		d = isqrt((long)i << 7);
		d = (L->halo_r - (d < L->moon_r ? L->moon_r : d)) * 256 /
		    (L->halo_r - L->moon_r);
		halo[i] = d > 0 ? (int)((long)d * d * d >> 16) * 330 >> 8 : 0;
	}
}

static int
sky_v(int y)
{
	long v;

	if (tall)			/* the same sky, drawn out */
		y = y * 33 / 64;
	v = (long)y * y / 500 * 560 / 500;

	return (v > 540 ? 540 : (int)v);
}

/* The moon's pixels in row y, dy below its centre. */
static void
moon_row(unsigned char *p, int y, int dy)
{
	static const signed char crater[][3] = {	/* x, y, radius */
		{ -20, -22, 14 }, { 12, -8, 9 }, { -30, 12, 8 },
		{ -6, 24, 17 }, { 28, 22, 7 }, { 22, -34, 8 }, { 40, -6, 5 },
		{ -44, -12, 5 }, { -8, -46, 5 }, { 18, 44, 6 }, { 6, 8, 4 }
	};
	struct { int x, y, r; } near[N(crater)], *k;	/* craters in this row */
	const int R = L->moon_r;
	int i, n = 0, l, v, cx, cy, r, q, dx, z = 0;
	long z2;

	for (i = 0; i < (int)N(crater); i++) {
		near[n].x = crater[i][0] * R / 64;
		near[n].y = dy - crater[i][1] * R / 64;
		near[n].r = crater[i][2] * R / 64;
		if (near[n].y <= near[n].r + 2 && near[n].y >= -near[n].r - 2)
			n++;
	}
	for (dx = -R; dx <= R; dx++) {
		z2 = (long)R * R - (long)dx * dx - (long)dy * dy;
		if (z2 < 0)
			continue;
		/* The root, from that of the pixel before. */
		while ((long)(z + 1) * (z + 1) <= z2)
			z++;
		while ((long)z * z > z2)
			z--;
		l = (-150 * dx - 105 * dy + 177 * z) / R;	/* light, 256 = 1 */
		if (l < 0)
			l = 0;
		v = 250 + l * 11 / 4;
		for (i = n, k = near; i > 0; i--, k++) {
			cx = dx - k->x;
			r = k->r;
			if (cx > r + 2 || cx < -r - 2)
				continue;
			cy = k->y;
			q = cx * cx + cy * cy;
			if (q <= r * r)		/* floor: shaded near the lit side */
				v -= 95 + (cx + cy < -r / 2 ? 55 : 0) -
				    (cx + cy > r / 2 ? 45 : 0);
			else if (q <= (r + 2) * (r + 2))
				v += cx + cy < 0 ? 80 : -40;
		}
		/* A dim edge keeps the dark side round. */
		p[L->moon_x + dx] = dither(v < 190 ? 190 : v, L->moon_x + dx, y);
	}
}

/* A row of one brightness. */
static void
flat_row(unsigned char *p, int v, int y)
{
	unsigned char m[8];
	int x;

	for (x = 0; x < 8; x++)
		m[x] = dither(v, x, y);
	for (x = 0; x < W; x += 8)	/* W is a multiple of 8 */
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
	int y, x = L->cabin_x, base = L->cabin_base;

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
		cx = L->cabin_x + 22 + i * i * 2 + i * 3;
		cy = L->cabin_base - 62 - i * 13;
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

/* A number 0..255 that depends only on the place. */
static int
noise_at(int x, int y)
{
	unsigned long h = (x * 374761393UL + y * 668265263UL) & 0xffffffffUL;

	h = ((h ^ (h >> 13)) * 1274126177UL) & 0xffffffffUL;
	return ((int)(h >> 16) & 255);
}

/*
 * A row of noise, smooth over cells of 32 pixels: c[x] for x0 <= x < x1, from
 * the cell i0 on.  Within a cell it is a straight line, so it needs one
 * addition a pixel.
 */
static void
cloud_row(unsigned char *c, int i0, int y, int x0, int x1)
{
	int j = y >> 5, fy = y & 31, i, x, a, b, v, step;

	i = x0 >> 5;
	b = noise_at(i0 + i, j) * (32 - fy) + noise_at(i0 + i, j + 1) * fy;
	for (; i << 5 < x1; i++) {
		a = b;
		b = noise_at(i0 + i + 1, j) * (32 - fy) +
		    noise_at(i0 + i + 1, j + 1) * fy;
		step = b - a;
		v = a << 5;
		for (x = i << 5; x < (i + 1) << 5; x++) {
			c[x] = v >> 10;
			v += step;
		}
	}
}

#define BAND		150	/* half the width of the Milky Way */

/* A pale band across the high sky, with a dark lane in it. */
static void
milky_way(unsigned char *s, int y0, int y1)
{
	static unsigned char bend[MAXW + 32], thick[MAXW + 32], dust[MAXW + 32];
	static unsigned char glow[BAND + 1];
	const unsigned char *m;
	unsigned char *p;
	int x, y, d, v, a, x0, x1, sky;

	if (glow[0] == 0)
		for (a = 0; a <= BAND; a++)
			glow[a] = (BAND - a) * (BAND - a) / BAND;
	for (y = y0; y < y1 && y < 860; y++) {
		/* The bend is at most 32: outside x0..x1 there is no band. */
		for (x0 = 0; x0 < W && y - band_y(x0) >= BAND + 32; x0 += 8)
			;
		for (x1 = W; x1 > x0 && y - band_y(x1 - 8) <= -BAND - 40; x1 -= 8)
			;
		if (x0 >= x1)
			continue;
		cloud_row(bend, 16, y, x0, x1);
		cloud_row(thick, 0, y, x0, x1);
		cloud_row(dust, 0, y + 320, x0, x1);
		sky = sky_v(y);
		m = bayer[y & 7];
		p = s + (y - y0) * W;
		for (x = x0; x < x1; x++) {
			d = y - band_y(x) + (bend[x] - 128) / 4;
			a = d < 0 ? -d : d;
			if (a >= BAND)
				continue;
			v = glow[a] * (64 + thick[x]) >> 8;
			a = d < 14 ? 14 - d : d - 14;
			if (a < 30)				/* dust */
				v -= v * (30 - a) * dust[x] >> 13;
			/* dither(); the sum is between 0 and 768 */
			p[x] = (sky + v + m[x & 7] * 4 + 2) >> 8;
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
	if (tall)
		milky_way(s, y0, y1);

	/* The halo, which adds to the sky, and the moon over it. */
	for (y = y0; y < y1; y++) {
		const unsigned char *m = bayer[y & 7];
		long q;

		dy = y - L->moon_y;
		if (dy < -L->halo_r || dy > L->halo_r)
			continue;
		p = s + (y - y0) * W;
		v = sky_v(y);
		dx = isqrt((long)L->halo_r * L->halo_r - (long)dy * dy);
		lim = L->moon_x + dx < W ? dx : W - 1 - L->moon_x;
		q = (long)dx * dx + (long)dy * dy;
		for (dx = -dx, x = L->moon_x + dx; dx <= lim; x++, dx++) {
			i = halo[q >> 7];
			q += 2 * dx + 1;
			if (i == 0)
				continue;
			/* Over the band of the Milky Way it is brighter. */
			if (tall && i < 60 && (p[x] << 8) > v)
				i += 60;
			i += v;
			p[x] = i >= 768 ? 3 : (i + m[x & 7] * 4 + 2) >> 8;
		}
		if (dy >= -L->moon_r && dy <= L->moon_r)
			moon_row(p, y, dy);
	}

	for (i = 0; i < nstar; i++) {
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
	if (y0 < L->far_end && y1 > L->far_top && !lit_set) {
		for (x = 0; x < W; x++) {
			lit_x[x] = lit(x);
			/* tongues of snow run down the gullies */
			top = far_y[x] + ((L->snow_end - far_y[x]) * 2 + 2) / 3;
			if (snow_y[x] > top)
				snow_y[x] = top;
		}
		lit_set = 1;
	}
	for (y = y0 > L->far_top ? y0 : L->far_top; y < y1 && y < L->far_end;
	    y++) {
		v = y > L->mist ? (y - L->mist) * 2 : 0;
		p = s + (y - y0) * W;
		/* The shadow of a crest slants away to the right.
		 * In portrait it begins at the summit. */
		dx = -((y - L->crest) / 2) - crag[y] +
		    (tall ? crag[L->crest] : 0);
		for (x = 0; x < W; x++) {
			top = far_y[x];
			if (y < top || y >= mid_y[x])
				continue;
			i = x + dx;
			if (i < 0)
				i = 0;
			else if (i >= W)
				i = W - 1;
			if (y < snow_y[x])
				end = lit_x[i] ? 610 : 465;
			else
				end = 225 + v;
			if (y - top < 2)
				end = lit_x[x] ? 680 : 420;
			p[x] = dither(end, x, y);
		}
	}

	/* Middle range: dark forest. */
	for (y = y0 > L->mid_top ? y0 : L->mid_top; y < y1; y++) {
		v = 70 + (y > L->mid_mist ? (y - L->mid_mist) * 2 : 0);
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
	for (y = y0 > L->near_top ? y0 : L->near_top; y < y1; y++) {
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

	for (i = 0; i < L->ntree; i++)
		pine(s, y0, L->tree[i][0], L->tree[i][1], L->tree[i][2]);
	cabin(s, y0);
	smoke(s, y0);
}

/* The picture as an image, generated strip by strip, each shown at once. */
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
		XPutImage(dpy, win, gc, sky_im, 0, y0, 0, y0, W, y - y0);
		XFlush(dpy);
		check();
	}
	free(s);
}

static void
sky_send(Drawable d)
{
	int i, y;

	for (i = 0; i < NSTRIP; i++) {
		y = STRIPY(i);
		XPutImage(dpy, d, gc, sky_im, 0, y, 0, y, W, STRIPY(i + 1) - y);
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

	for (i = 0, k = 0; i < nstar; i++) {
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
	/* Portrait has the same windows in other places. */
	static const short at[9][2] = {
		{ 160, 24 }, { 40, 262 }, { 354, 330 }, { 40, 470 },
		{ 134, 600 }, { 246, 846 }, { 46, 868 }, { 218, 943 },
		{ 48, 210 }
	};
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
			window(tall ? 24 : 36, tall ? 1092 : 520, 270, 172,
			    "Terminal", 0, 1);
		} else
			window((tall ? at[k][0] : table[k].x) + dx,
			    (tall ? at[k][1] : table[k].y) + dy, table[k].w,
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

#define SX		(tall ? 48 : 320)	/* the text panel */
#define SY		(tall ? 400 : 112)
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
	const char *line = story[n % STORY];
	char buf[COLS + 8];

	if (tall && strstr(line, "1280 x 720") != NULL)
		line = "    picture  720 x 1280 at 60 Hz, two bits a pixel";
	sprintf(buf, "%4d  %-70.70s", (n + 1) % 1000, line);
	XDrawImageString(dpy, win, txt, SX + 16, SY + row * LH + 11, buf,
	    COLS);
	pixels += (unsigned long)COLS * font->max_bounds.width *
	    (font->ascent + font->descent);
}

static void report(struct result *);

static void
scroll_scene(struct result *r)
{
	int i, first = ROWS;
	int n = endless ? ENDLESS_LINES : amount(SCROLL_LINES);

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
again:
	for (i = 0; i < n; i++) {
		XCopyArea(dpy, win, win, gc, SX, SY + LH, SW, SH - LH, SX, SY);
		pixels += (unsigned long)SW * (SH - LH);
		story_line(first + i, ROWS - 1);
		XFlush(dpy);
		if ((i & 7) == 7)
			check();
	}
	r->ms = t_end();
	r->ops = n;
	r->pixels = pixels;
	if (endless) {			/* check() ends it */
		report(r);
		first = (first + n) % (STORY * 1000);
		pixels = 0;
		t_start();
		goto again;
	}
}

/* ---- ball ---- */

#define BD		112		/* size of the ball's pixmaps */
#define BR		55
#define PHASES		8
#define BUFW		176
#define BUFH		176
#define FLOOR		(tall ? 1206 : 674)	/* where the ball meets the snow */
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

/* A triangle wave: where something bouncing between 0 and len is after d. */
static int
bounce(int d, int len)
{

	d %= 2 * len;
	return (d < len ? d : 2 * len - d);
}

/*
 * Portrait is narrow.  To keep the pixel counts, things move there by the
 * same steps as in landscape and turn where the screen ends.
 */
static void
walk(int *at, int *dir, int step, int max)
{

	if (*at + *dir * step > max || *at + *dir * step < 0)
		*dir = -*dir;
	*at += *dir * step;
}

/* Where the ball is in landscape, before its margin. */
static int
ball_x(int f)
{

	return (bounce(90 + f * STEPX, MAXW - BD - 48));
}

static struct { short x, fwd; } path[BALL_FRAMES];	/* portrait */

static void
ball_path(void)
{
	int f, x = 12, dir = 1;	/* chosen: same pixels, ends in the open */

	for (f = 0; f < BALL_FRAMES; f++) {
		if (f > 0)
			walk(&x, &dir, abs(ball_x(f) - ball_x(f - 1)),
			    W - BD - 48);
		path[f].x = x;
		path[f].fwd = dir > 0;
	}
}

static void
ball_at(int f, struct ball *b)
{
	int t = f % BOUNCE, x, h, w, fwd;

	if (tall) {
		x = path[f].x;
		fwd = path[f].fwd;
	} else {
		x = ball_x(f);
		fwd = (90 + f * STEPX) % (2 * (MAXW - BD - 48)) < MAXW - BD - 48;
	}
	b->x = 24 + x;
	h = 4 * JUMP * t * (BOUNCE - t) / (BOUNCE * BOUNCE);
	b->y = FLOOR - BD - h;
	b->phase = (fwd ? PHASES - 1 - f % PHASES : f % PHASES);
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
	if (tall)
		ball_path();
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

/* Where the window is in landscape after i steps. */
#define DRAG_X(i)	bounce(60 + (i) * DSTEPX, MAXW - DW - 5)
#define DRAG_Y(i)	bounce(250 + (i) * DSTEPY, 720 - DH - 5)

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
	int xdir = 1, ydir = 1;

	restore_sky();
	x = tall ? 100 : DRAG_X(0);
	y = tall ? 600 : DRAG_Y(0);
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
		if (tall) {
			nx = x;
			ny = y;
			walk(&nx, &xdir, abs(DRAG_X(i) - DRAG_X(i - 1)), W - w);
			walk(&ny, &ydir, abs(DRAG_Y(i) - DRAG_Y(i - 1)), H - h);
		} else {
			nx = DRAG_X(i);
			ny = DRAG_Y(i);
		}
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
		if (tall) {	/* turned over: lines of the same lengths */
			short v = p[i].x;

			p[i].x = p[i].y;
			p[i].y = v;
		}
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
report(struct result *r)
{
	char s[32];

	fmt_op(s, r);
	printf("xgray %s: %lu operations, %lu ms, %s ms per operation, "
	    "%lu kilopixels per second\n", r->name, r->ops, r->ms, s, kpx(r));
	fflush(stdout);
}

static void
table(const struct result *res)
{
	const int x = tall ? 30 : 240, y = tall ? 356 : 150;
	const int w = tall ? 660 : 800, h = tall ? 536 : 378;
	char s[32], line[120];
	int i, ly, n = 0;

	restore_sky();
	window(x, y, w, h, "xgray -- gray demo and drawing benchmark", -1, 1);
	fill(win, 3, x + 14, y + 36, w - 28, h - 58);
	bevel(win, x + 14, y + 36, w - 28, h - 58, 0, 3);
	if (tall) {		/* two lines a scene */
		sprintf(line, "%-8s%-30s", "scene", "drawn with");
		text(win, bold, 0, x + 60, y + 64, line);
		sprintf(line, "%14s%14s%14s%14s", "operations", "time ms",
		    "ms/op", "kpixel/s");
		text(win, bold, 0, x + 124, y + 82, line);
	} else {
		sprintf(line, "%-8s%-30s%11s%10s%12s%10s", "scene",
		    "drawn with", "operations", "time ms", "ms/op", "kpixel/s");
		text(win, bold, 0, x + 80, y + 70, line);
	}
	fill(win, 0, x + 40, y + (tall ? 92 : 80), w - 80, 2);
	for (i = 0; i < NSCENE; i++) {
		if (!res[i].done)
			continue;
		ly = y + (tall ? 122 + n * 60 : 108 + n * 32);
		if (++n & 1)
			fill(win, 2, x + 30, ly - 20, w - 60, tall ? 56 : 30);
		XSetFont(dpy, txt, font->fid);
		XSetForeground(dpy, txt, pix[0]);
		fmt_op(s, &res[i]);
		if (tall) {
			text(win, bold, 0, x + 60, ly, res[i].name);
			text(win, font, 0, x + 124, ly, scene[i].what);
			sprintf(line, "%14lu%14lu%14s%14lu", res[i].ops,
			    res[i].ms, s, kpx(&res[i]));
			text(win, font, 0, x + 124, ly + 22, line);
		} else {
			sprintf(line, "%-8s%-30s%11lu%10lu%12s%10lu",
			    res[i].name, scene[i].what, res[i].ops, res[i].ms,
			    s, kpx(&res[i]));
			XDrawString(dpy, win, txt, x + 80, ly, line,
			    strlen(line));
		}
	}
	fill(win, 0, x + 40, y + h - 62, w - 80, 1);
	ctext(win, font, 1, x + w / 2, y + h - 36,
	    tall ? "nano68k: 68030-class CPU, no FPU, 720 x 1280 in four grays"
	    : "nano68k: 68030-class CPU, no FPU, 1280 x 720 in four grays");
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
	if (root.height > root.width) {
		if (root.width < 720 || root.height < 1280) {
			fprintf(stderr, "xgray: a portrait screen needs "
			    "720x1280, this one is %dx%d\n", root.width,
			    root.height);
			exit(1);
		}
		W = 720;
		H = 1280;
		tall = 1;
		L = &high;
	}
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
	endless = loop && only != NULL;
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
			report(&res[i]);
			if (!endless)
				hold(HOLD_MS);
		}
		if (endless)
			continue;
		table(res);
		printf("xgray: done\n");
		fflush(stdout);
		hold(TABLE_MS);
	} while (loop);
	leave();
	return (0);
}
