/*
 * Quick text with two bits per pixel for the X server on nano68k:
 * docs/os/xserver.md, "Text with two bits per pixel". Tested by scripts/check-xtext.sh.
 *
 * The glyphs of a string are first put together with one bit per pixel, then
 * each row is widened to two bits and written 32 bits at a time. So each word
 * of the framebuffer is touched once, and read only where pixels must stay.
 *
 * Big-endian only, as the server is: pixel 0 is in the top bits, and the bytes
 * of a word are taken from the left.
 */
#include <string.h>
#include "fb.h"
#include "fontstruct.h"
#include "dixfontstr.h"

/* Words for one string: 64 rows of 1024 pixels. Larger strings go the old way. */
#define BUFWORDS	2048

static FbStip buf[BUFWORDS];

/* Eight pixels with one bit each to eight with two. The other values are for the test. */
#ifdef NANOTEXT_BAD_TABLE
#define PAIRS(b)	((FbBits) (fbStipplePairs[b] ^ ((b) == 0x18 ? 0x100 : 0)))
#else
#define PAIRS(b)	((FbBits) fbStipplePairs[b])
#endif
#ifdef NANOTEXT_BAD_SHIFT
#define SPILL(s)	(31 - (s))
#else
#define SPILL(s)	(32 - (s))
#endif
#ifdef NANOTEXT_BAD_MASK
#define RIGHT(n)	(FB_ALLONES << (2 * (n) + 2))
#else
#define RIGHT(n)	(FB_ALLONES << (2 * (n)))
#endif
#ifdef NANOTEXT_BAD_PAD
#define WIDTH(w)	FB_ALLONES
#else
#define WIDTH(w)	(FB_ALLONES << (32 - (w)))
#endif

#define PUT(d, v, m) \
    (*(d) = (m) == FB_ALLONES ? (v) : (*(d) & ~(m)) | ((v) & (m)))

/*
 * v = the next sixteen pixels of the string, widened to a word of the
 * framebuffer; s moves on. at must be zero above its low byte, and stays so. In
 * assembler, and a macro, because else gcc 2.95 keeps the halves, s and at in
 * memory.
 */
#ifdef NANOTEXT_BAD_TABLE
#define EXPAND(v, s, at) \
    ((v) = PAIRS ((s)[0]) << 16 | PAIRS ((s)[1]), (s) += 2)
#else
#define EXPAND(v, s, at) \
    __asm__ ("move.b (%1)+,%2\n\t" \
	     "move.w (%3,%2.l*2),%0\n\t" \
	     "swap %0\n\t" \
	     "move.b (%1)+,%2\n\t" \
	     "move.w (%3,%2.l*2),%0" \
	     : "=&d" (v), "+a" (s), "+d" (at) \
	     : "a" (fbStipplePairs))
#endif

/*
 * The loops below are functions of their own, so that the compiler has the
 * registers for them: they are where the time goes.
 */

/* One glyph into the string, where its rows fit in one word of it. */
static void
glyphOne (FbStip *p, const FbStip *g, int rows, int stride, int shift, FbStip mask)
{
    do
    {
	*p |= (*g++ & mask) >> shift;
	p += stride;
    } while (--rows);
}

/* The same where they are spread over two words. */
static void
glyphTwo (FbStip *p, const FbStip *g, int rows, int stride, int shift, FbStip mask)
{
    do
    {
	FbStip	bits = *g++ & mask;

	p[0] |= bits >> shift;
	p[1] |= bits << SPILL (shift);
	p += stride;
    } while (--rows);
}

/* Words first to last (n + 1 of them) of a row that is all background and text. */
static void
rowOpaque (FbBits *d, const unsigned char *s, int n, FbBits diff, FbBits bg,
	   FbBits lmask, FbBits rmask)
{
    unsigned long   at = 0;
    FbBits	    v;

    if (n)
    {
	EXPAND (v, s, at);
	v = bg ^ (v & diff);
	PUT (d, v, lmask);
	d++;
	while (--n)
	{
	    EXPAND (v, s, at);
	    *d++ = bg ^ (v & diff);
	}
	lmask = FB_ALLONES;
    }
    lmask &= rmask;
    EXPAND (v, s, at);
    v = bg ^ (v & diff);
    PUT (d, v, lmask);
}

/* A row of text without background: only words with text are touched. */
static void
rowInk (FbBits *d, const unsigned char *s, int n, FbBits fg)
{
    unsigned long   at = 0;

    do
    {
	FbBits	ink;

	EXPAND (ink, s, at);
	if (ink)
	    PUT (d, fg, ink);
	d++;
    } while (--n >= 0);
}

/*
 * Draws the string and returns TRUE, or draws nothing and returns FALSE if the
 * old code must do it. x and y are relative to the drawable. With image, the
 * background of the string is drawn too.
 */
Bool
nanoText (DrawablePtr	pDrawable,
	  GCPtr		pGC,
	  int		x,
	  int		y,
	  unsigned int	nglyph,
	  CharInfoPtr	*ppci,
	  Bool		image)
{
    FbGCPrivPtr	pPriv = fbGetGCPrivate (pGC);
    CharInfoPtr	pci;
    FbBits	*dst, *row, *d;
    FbStride	dstStride;
    int		dstBpp, dstXoff, dstYoff;
    int		ascent, descent, regular;
    int		ux1, ux2, uy1, uy2;		/* all that is drawn */
    int		bx1, bx2, by1, by2;		/* background */
    int		pen, w, h, i, r, px0, nw, w0, w1, n, whole;
    FbBits	fg, bg, diff, lmask, rmask, ink, back, m;
    const unsigned char *s;

    if (pDrawable->bitsPerPixel != 2 || pGC->fillStyle != FillSolid ||
	pGC->alu != GXcopy || pPriv->pm != FB_ALLONES)
	return FALSE;

    x += pDrawable->x;
    y += pDrawable->y;
    ascent = image ? FONTASCENT (pGC->font) : 0;
    descent = image ? FONTDESCENT (pGC->font) : 0;
    /* The old code fills no background for equal cells, each glyph brings its own. */
    regular = image && TERMINALFONT (pGC->font);

    ux1 = uy1 = 32767 * 2;
    ux2 = uy2 = -32768 * 2;
    pen = x;
    for (i = 0; i < nglyph; i++)
    {
	pci = ppci[i];
	w = GLYPHWIDTHPIXELS (pci);
	h = GLYPHHEIGHTPIXELS (pci);
	if (regular && (pci->metrics.leftSideBearing != 0 || w <= 0 ||
			pci->metrics.characterWidth != w ||
			pci->metrics.ascent != ascent ||
			pci->metrics.descent != descent))
	    return FALSE;
	if (w && h)
	{
	    if (w < 0 || w > 32 || h < 0)
		return FALSE;
	    n = pen + pci->metrics.leftSideBearing;
	    if (n < ux1)
		ux1 = n;
	    if (n + w > ux2)
		ux2 = n + w;
	    n = y - pci->metrics.ascent;
	    if (n < uy1)
		uy1 = n;
	    if (n + h > uy2)
		uy2 = n + h;
	}
	pen += pci->metrics.characterWidth;
    }

    bx1 = bx2 = by1 = by2 = 0;
    if (image && pen != x && ascent + descent > 0)
    {
	bx1 = pen < x ? pen : x;
	bx2 = pen < x ? x : pen;
	by1 = y - ascent;
	by2 = y + descent;
	if (bx1 < ux1)
	    ux1 = bx1;
	if (bx2 > ux2)
	    ux2 = bx2;
	if (by1 < uy1)
	    uy1 = by1;
	if (by2 > uy2)
	    uy2 = by2;
    }
    if (ux1 >= ux2)
	return TRUE;
    if (!fbGlyphIn (fbGetCompositeClip (pGC), ux1, uy1, ux2 - ux1, uy2 - uy1))
	return FALSE;

    fbGetDrawable (pDrawable, dst, dstStride, dstBpp, dstXoff, dstYoff);
    px0 = (ux1 + dstXoff) & ~31;
    nw = ((ux2 + dstXoff - px0 - 1) >> 5) + 1;
    h = uy2 - uy1;
    if (h > BUFWORDS || nw > BUFWORDS / h)
	return FALSE;
    memset (buf, 0, nw * h * sizeof (FbStip));

    pen = x + dstXoff - px0;
    for (i = 0; i < nglyph; i++)
    {
	pci = ppci[i];
	w = GLYPHWIDTHPIXELS (pci);
	n = GLYPHHEIGHTPIXELS (pci);
	if (w && n)
	{
	    FbStip	*g = (FbStip *) FONTGLYPHBITS (0, pci);
	    FbStip	*p, mask = WIDTH (w);
	    int		at = pen + pci->metrics.leftSideBearing;
	    int		shift = at & 31;

	    p = buf + (y - pci->metrics.ascent - uy1) * nw + (at >> 5);
	    (shift + w <= 32 ? glyphOne : glyphTwo) (p, g, n, nw, shift, mask);
	}
	pen += pci->metrics.characterWidth;
    }

    /* From here on x is in pixels of the pixmap, and w0, w1 count its words. */
    ux1 += dstXoff;
    ux2 += dstXoff;
    w0 = ux1 >> 4;
    w1 = (ux2 - 1) >> 4;
    fg = pPriv->fg;
    bg = pPriv->bg;
    diff = fg ^ bg;
    /* Is every pixel that is drawn part of the background box? */
    whole = bx1 < bx2 && bx1 + dstXoff == ux1 && bx2 + dstXoff == ux2;
    lmask = rmask = 0;
    if (bx1 < bx2)
    {
	bx1 += dstXoff;
	bx2 += dstXoff;
	lmask = FB_ALLONES >> (2 * (bx1 & 15));
	rmask = RIGHT (15 - ((bx2 - 1) & 15));
    }

    row = dst + (uy1 + dstYoff) * dstStride;
    for (r = 0; r < h; r++, row += dstStride)
    {
	int inbox = uy1 + r >= by1 && uy1 + r < by2;

	s = (const unsigned char *) (buf + r * nw) + (w0 - (px0 >> 4)) * 2;
	d = row + w0;
	if (inbox && whole)
	    rowOpaque (d, s, w1 - w0, diff, bg, lmask, rmask);
	else if (!inbox)
	    rowInk (d, s, w1 - w0, fg);
	else
	{
	    /* Text reaches out of the background box: rare. */
	    unsigned long   at = 0;

	    for (i = w0; i <= w1; i++, d++)
	    {
		EXPAND (ink, s, at);
		back = 0;
		if (i >= (bx1 >> 4) && i <= ((bx2 - 1) >> 4))
		{
		    back = FB_ALLONES;
		    if (i == (bx1 >> 4))
			back &= lmask;
		    if (i == ((bx2 - 1) >> 4))
			back &= rmask;
		}
		m = back | ink;
		if (m)
		{
		    ink = (fg & ink) | (bg & ~ink);
		    PUT (d, ink, m);
		}
	    }
	}
    }
    return TRUE;
}
