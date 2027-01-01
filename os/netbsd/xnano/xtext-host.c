/*
 * The quick text routine against the old code of fb, on random fonts, strings,
 * positions, colours and clips: the memory must be the same after each string.
 * Runs with no system under it on qemu-system-m68k, so it is big-endian 68k
 * code from the compiler that builds the server. See scripts/check-xtext.sh.
 */
#include <string.h>
#include "fb.h"
#include "servermd.h"
#include "fontstruct.h"
#include "dixfontstr.h"
#include "scrnintstr.h"
#include "globals.h"

#ifndef STRINGS
#define STRINGS		30000
#endif
#define NEEDED		10000		/* at least so many must go the quick way */

#define WIDE		320		/* pixels of the pixmap */
#define HIGH		96
#define STRIDE		(WIDE / 16)	/* words */
#define GUARD		64		/* words before and after */
#define WORDS		(GUARD + STRIDE * HIGH + GUARD)

#define NGLYPH		64		/* glyphs of one font */
#define MAXLEN		48

extern Bool quickText(DrawablePtr, GCPtr, int, int, unsigned int, CharInfoPtr *, Bool);

static FbBits	back[WORDS], old[WORDS], mem[WORDS];
static int	useOld, quick;

/* fbPolyGlyphBlt and fbImageGlyphBlt ask here, as in the server. */
Bool
nanoText(DrawablePtr d, GCPtr gc, int x, int y, unsigned int n, CharInfoPtr *ppci, Bool image)
{
    if (useOld || !quickText(d, gc, x, y, n, ppci, image))
	return FALSE;
    quick++;
    return TRUE;
}

/* ---- what is missing without a system ---- */

static void
say(const char *s)
{
    while (*s)
	*(volatile unsigned long *) 0xff008000 = *s++;	/* the console of qemu */
}

static void
num(long v)
{
    char    b[16], *p = b + sizeof b;
    unsigned long u = v < 0 ? -v : v;

    *--p = 0;
    do
	*--p = '0' + u % 10;
    while (u /= 10);
    if (v < 0)
	*--p = '-';
    say(p);
}

static void
leave(void)
{
    *(volatile unsigned long *) 0xff009004 = 2;		/* halt the machine */
    for (;;)
	;
}

int fbGCPrivateIndex, fbWinPrivateIndex;	/* fballpriv.c is not linked */
PaddingInfo PixmapWidthPaddingInfo[33];		/* named by fbimage.c, not used */
WindowPtr *WindowTable;

static char heap[65536];
static int used;

pointer
Xalloc(unsigned long n)
{
    char    *p = heap + used;

    used += (n + 11) & ~3;
    if (used > sizeof heap)
    {
	say("out of memory\n");
	leave();
    }
    *(unsigned long *) p = n;
    return p + 4;
}

pointer
Xrealloc(pointer o, unsigned long n)
{
    pointer p = Xalloc(n);

    if (o)
	memcpy(p, o, ((unsigned long *) o)[-1] < n ? ((unsigned long *) o)[-1] : n);
    return p;
}

void Xfree(pointer p) { }

/* ---- random things ---- */

static unsigned long seed = 68030;

static unsigned long
rnd32(void)
{
    seed ^= seed << 13;
    seed ^= seed >> 17;
    seed ^= seed << 5;
    return seed;
}

static int
rnd(int a, int b)		/* a to b */
{
    return a + (int) ((rnd32() >> 8) % (unsigned) (b - a + 1));
}

static CharInfoRec  glyphs[NGLYPH];
static FbStip	    bits[NGLYPH * 24 + NGLYPH];
static FontRec	    font;
enum { CELLS, UNEVEN, ANY, KINDS };

/* CELLS: equal cells. UNEVEN: says so but is not. ANY: everything differs. */
static void
newFont(int kind)
{
    int	    w = rnd(0, 3) ? rnd(4, 13) : rnd(1, 32);
    int	    a = rnd(1, 14), d = rnd(0, 5);
    FbStip  *b = bits;
    int	    i, k, n;

    font.info.fontAscent = a;
    font.info.fontDescent = d;
    font.info.terminalFont = kind != ANY;
    for (i = 0; i < NGLYPH; i++)
    {
	xCharInfo *m = &glyphs[i].metrics;

	m->leftSideBearing = 0;
	m->rightSideBearing = w;
	m->characterWidth = w;
	m->ascent = a;
	m->descent = d;
	if (kind == ANY || (kind == UNEVEN && !rnd(0, 7)))
	{
	    int	gw = rnd(0, 20) ? rnd(0, 16) : rnd(17, 32);

	    if (!rnd(0, 300))
		gw = rnd(33, 40);		/* too wide for the quick way */
	    m->leftSideBearing = rnd(0, 2) ? rnd(0, 2) : rnd(-6, 6);
	    m->rightSideBearing = m->leftSideBearing + gw;
	    m->characterWidth = rnd(0, 20) ? gw + rnd(-2, 3) : rnd(-8, 20);
	    m->ascent = rnd(-2, 16);
	    m->descent = rnd(-2, 7);
	    if (m->ascent + m->descent < 0)
		m->descent = -m->ascent;
	}
	glyphs[i].bits = (char *) b;
	/* Also the bits beyond the width are random: they must not show. */
	n = GLYPHHEIGHTPIXELS(&glyphs[i]) *
	    (GLYPHWIDTHBYTESPADDED(&glyphs[i]) / sizeof (FbStip));
	for (k = 0; k < n && b < bits + sizeof bits / sizeof bits[0]; k++)
	    *b++ = rnd32() & (rnd(0, 1) ? rnd32() : ~0UL);
	if (k < n)
	{
	    say("font too large\n");
	    leave();
	}
    }
}

static int
differ(void)
{
    int	    i;

    for (i = 0; i < WORDS; i++)
	if (old[i] != mem[i])
	    return i;
    return -1;
}

int
main(void)
{
    static PixmapRec	pix;
    static WindowRec	win;
    static DevUnion	winPriv[1], gcPriv[1];
    static FbGCPrivRec	priv;
    static GC		gc;
    static RegionRec	clip;
    static CharInfoPtr	list[MAXLEN];
    static const char	*names[] = { "image, equal cells", "image, uneven cells",
				     "image, other fonts", "without background" };
    int			total[4], done[4];
    int			s, i, n, was, kind = 0, class;

    fbGCPrivateIndex = 0;
    fbWinPrivateIndex = 0;
    gcPriv[0].ptr = &priv;
    gc.devPrivates = gcPriv;
    gc.font = &font;
    winPriv[0].ptr = &pix;
    win.devPrivates = winPriv;
    pix.drawable.type = DRAWABLE_PIXMAP;
    pix.drawable.bitsPerPixel = 2;
    pix.drawable.depth = 2;
    pix.drawable.width = WIDE;
    pix.drawable.height = HIGH;
    pix.devKind = STRIDE * 4;
    win.drawable = pix.drawable;
    win.drawable.type = DRAWABLE_WINDOW;
    memset(total, 0, sizeof total);
    memset(done, 0, sizeof done);
    for (i = 0; i < WORDS; i++)
	back[i] = rnd32();

    for (s = 0; s < STRINGS; s++)
    {
	DrawablePtr	d = rnd(0, 1) ? &win.drawable : &pix.drawable;
	Bool		image = rnd(0, 2) != 0;
	int		x, y, fg, bg, alu, planes, at;
	BoxRec		box;

	if (s % 32 == 0)
	    newFont(kind = rnd(0, KINDS - 1));
	class = image ? kind : 3;
	n = rnd(0, 7) ? rnd(1, rnd(0, 3) ? 12 : MAXLEN) : rnd(0, 1);
	for (i = 0; i < n; i++)
	    list[i] = &glyphs[rnd(0, NGLYPH - 1)];

	/* Mostly inside, some over the edges or far outside. */
	d->x = d->type == DRAWABLE_WINDOW ? rnd(0, 40) : 0;
	d->y = d->type == DRAWABLE_WINDOW ? rnd(0, 10) : 0;
	x = (rnd(0, 7) ? rnd(6, 80) : rnd(-60, WIDE + 20)) - d->x;
	y = (rnd(0, 7) ? rnd(18, HIGH - 14) : rnd(-20, HIGH + 20)) - d->y;

	/* The clip: all of the pixmap, or one or two boxes in it. */
	box.x1 = 0, box.y1 = 0, box.x2 = WIDE, box.y2 = HIGH;
	if (!rnd(0, 5))
	{
	    box.x1 = rnd(0, 60), box.x2 = rnd(box.x1 + 1, WIDE);
	    box.y1 = rnd(0, 30), box.y2 = rnd(box.y1 + 1, HIGH);
	}
	miRegionInit(&clip, &box, 1);
	if (!rnd(0, 7))
	{
	    RegionRec	more;

	    box.x1 = rnd(0, WIDE - 2), box.x2 = rnd(box.x1 + 1, WIDE);
	    box.y1 = rnd(0, HIGH - 2), box.y2 = rnd(box.y1 + 1, HIGH);
	    miRegionInit(&more, &box, 1);
	    miUnion(&clip, &clip, &more);
	    miRegionUninit(&more);
	}
	gc.pCompositeClip = &clip;

	/* What fbValidateGC makes of colours, function and planes. */
	fg = rnd(0, 3), bg = rnd(0, 3);
	alu = rnd(0, 30) ? GXcopy : GXxor;
	planes = rnd(0, 30) ? 3 : rnd(0, 2);
	gc.alu = alu;
	gc.fillStyle = FillSolid;
	gc.planemask = planes;
	priv.fg = fg * 0x55555555UL;
	priv.bg = bg * 0x55555555UL;
	priv.pm = planes * 0x55555555UL;
	priv.and = fbAnd(alu, priv.fg, priv.pm);
	priv.xor = fbXor(alu, priv.fg, priv.pm);
	priv.bgand = fbAnd(alu, priv.bg, priv.pm);
	priv.bgxor = fbXor(alu, priv.bg, priv.pm);

	was = quick;
	for (useOld = 1; useOld >= 0; useOld--)
	{
	    FbBits  *to = useOld ? old : mem;

	    memcpy(to, back, sizeof back);
	    pix.devPrivate.ptr = to + GUARD;
	    (image ? fbImageGlyphBlt : fbPolyGlyphBlt) (d, &gc, x, y, n, list, NULL);
	}
	total[class]++;
	done[class] += quick - was;
	at = differ();
	if (at >= 0)
	{
	    say("XTEXT FAILED at string "), num(s);
	    say(": "), say(names[class]);
	    say(", length "), num(n), say(", x "), num(x + d->x), say(", y "), num(y + d->y);
	    say(", row "), num((at - GUARD) / STRIDE);
	    say(", pixels from "), num((at - GUARD) % STRIDE * 16);
	    say("\n");
	    leave();
	}
	miRegionUninit(&clip);

	/* Another background for the next strings. */
	back[rnd(0, WORDS - 1)] = rnd32();
    }

    /* What must not be taken at all. */
    gc.alu = GXcopy, priv.pm = FB_ALLONES, n = 1, list[0] = &glyphs[0];
    gc.fillStyle = FillStippled;
    was = quickText(&pix.drawable, &gc, 40, 40, n, list, FALSE);
    gc.fillStyle = FillSolid;
    pix.drawable.bitsPerPixel = 1;
    was += quickText(&pix.drawable, &gc, 40, 40, n, list, FALSE);
    pix.drawable.bitsPerPixel = 2;
    if (was)
    {
	say("XTEXT FAILED: a stipple or one bit per pixel was taken\n");
	leave();
    }

    for (i = 0; i < 4; i++)
	say(names[i]), say(": "), num(total[i]), say(" strings, "),
	    num(done[i]), say(" the quick way\n");
    if (STRINGS >= 2 * NEEDED && quick < NEEDED)
	say("XTEXT FAILED: too few went the quick way\n");
    else
	say("XTEXT PASSED: "), num(s), say(" strings, "), num(quick), say(" the quick way\n");
    leave();
    return 0;
}

void
start(void)
{
    static long stack[16384];

    __asm__ __volatile__ ("move.l %0,%%sp" : : "a" (stack + 16384));
    main();
}
