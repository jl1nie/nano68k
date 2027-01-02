/*
 * Host side of the test of fbpack.h: packs made-up pictures and leaves, for each, NAME.txt (what fbshot would write),
 * NAME.raw (the picture without padding) and a line in `list`. host/examples/shotcheck.rs unpacks and compares.
 * Run by scripts/check-fbshot.sh. Usage: fbshot-test DIR
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "fbpack.h"

static unsigned seed = 1;
static FILE *out;

static int
roll(int n)
{

	return (rand_r(&seed) % n);
}

static void
put(const char *text, int len)
{

	if (len <= 0 || len > FBPACK_CHUNK || fwrite(text, 1, len, out) != (size_t)len) {
		fprintf(stderr, "FAIL: a piece of %d bytes\n", len);
		exit(1);
	}
}

static FILE *
create(const char *dir, const char *name, const char *end)
{
	char path[512];
	FILE *f;

	snprintf(path, sizeof(path), "%s/%s%s", dir, name, end);
	if ((f = fopen(path, "wb")) == NULL) {
		perror(path);
		exit(1);
	}
	return (f);
}

enum { EMPTY, WHITE, VSTRIPES, HSTRIPES, PERIOD1, PERIOD2, PERIOD4, GRAY, TEXT, RANDOM, KINDS };
static const char *kinds[] = { "empty", "white", "vstripes", "hstripes", "period1", "period2", "period4", "gray",
    "text", "random" };

static void
draw(unsigned char *mem, int kind, int len, int height, int depth, int stride)
{
	static unsigned char rows[4][FBPACK_LINE], glyph[96][16];
	static const unsigned char bayer[4] = { 0x88, 0x22, 0x88, 0x00 };
	int x, y, i;

	for (i = 0; i < 4; i++)
		for (x = 0; x < len; x++)
			rows[i][x] = roll(256);
	for (i = 1; i < 96; i++)		/* glyph 0 is the space */
		for (y = 3; y < 13; y++)
			glyph[i][y] = roll(256) & 0x7e;
	/*
	 * The padding holds rubbish: none of it belongs to the picture. Not in the empty one, as on the screen, so that
	 * blank lines of any length take their short way.
	 */
	for (i = 0; i < height * stride; i++)
		mem[i] = kind == EMPTY ? 0 : roll(256);
	for (y = 0; y < height; y++)
		for (x = 0; x < len; x++) {
			unsigned char *p = &mem[y * stride + x];

			switch (kind) {
			case EMPTY:	*p = 0; break;
			case WHITE:	*p = 0xff; break;
			case VSTRIPES:	*p = depth == 1 ? 0xf0 : 0x1b; break;
			case HSTRIPES:	*p = y / 3 % 2 ? 0xff : 0; break;
			case PERIOD1:	*p = rows[0][x]; break;
			case PERIOD2:	*p = rows[y % 2][x]; break;
			case PERIOD4:	*p = rows[y % 4][x]; break;
			case GRAY:	*p = depth == 1 ? bayer[y % 4] : y % 2 ? 0x99 : 0x66; break;
			case RANDOM:	*p = roll(256); break;
			}
		}
	if (kind != TEXT)
		return;
	/* 8x16 characters, about a third of the places empty, as on a console or in xterm. */
	for (y = 0; y < height; y += 16)
		for (x = 0; x < len; x += depth) {
			int c = roll(3) ? roll(96) : 0, row, b;

			for (row = 0; row < 16 && y + row < height; row++)
				for (b = 0; b < depth && x + b < len; b++) {
					int v = glyph[c][row];

					if (depth == 2)		/* each pixel twice as wide in bits */
						for (v = 0, i = 0; i < 4; i++)
							v |= (glyph[c][row] >> (4 * !b + i) & 1) * 3 << (2 * i);
					mem[(y + row) * stride + x + b] = v;
				}
		}
}

static void
one(const char *dir, FILE *list, const char *shape, int kind, int width, int height, int depth, int turn, int stride)
{
	static unsigned int aligned[FBPACK_LINE / 4 * 2048];
	unsigned char *mem = (unsigned char *)aligned, *exact;
	int len = width * depth / 8, y, i, most = 0;
	char name[128];

	draw(mem, kind, len, height, depth, stride);
	snprintf(name, sizeof(name), "%s-%dx%dx%d-%s", shape, width, height, depth, kinds[kind]);
	out = create(dir, name, ".raw");
	for (y = 0; y < height; y++)
		fwrite(mem + y * stride, 1, len, out);
	fclose(out);
	/* Memory of exactly the picture's size, so that the sanitizer sees a look outside it. */
	if ((exact = malloc((size_t)height * stride)) == NULL)
		exit(1);
	memcpy(exact, mem, (size_t)height * stride);
	out = create(dir, name, ".txt");
	fbpack(exact, width, height, depth, turn, stride, put);
	fclose(out);
	free(exact);
	/*
	 * The most text a full screen may need: lines that repeat cost about 5 bytes each before base64, which says
	 * that the right line above was chosen.
	 */
	if (height >= 720) {
		int repeat = kind <= WHITE || kind == VSTRIPES ? 0 : kind == PERIOD1 ? 1 : kind == PERIOD2 ||
		    kind == GRAY ? 2 : kind == PERIOD4 ? 4 : -1;

		if (repeat >= 0) {
			i = (repeat + 1) * (len + 8) + height * (len / 128 * 2 + 5);
			most = i * 4 / 3 * 78 / 76 + 100;
		}
	}
	fprintf(list, "%s %d %d %d %d\n", name, width, height, depth, most);
}

int
main(int argc, char **argv)
{
	static const int small[][4] = {		/* width, height, depth, stride */
		{ 8, 1, 1, 4 }, { 8, 9, 1, 4 }, { 24, 3, 1, 4 }, { 40, 5, 1, 12 }, { 4, 7, 2, 4 }, { 12, 9, 2, 4 },
		{ 16, 2, 2, 4 }, { 88, 13, 1, 12 }, { 720, 4, 1, 96 }, { 1032, 6, 1, 132 }, { 2048, 5, 2, 512 },
	};
	FILE *list;
	int kind, depth, i;
	char shape[32];

	if (argc != 2)
		return (2);
	list = create(argv[1], "list", "");
	for (kind = 0; kind < KINDS; kind++) {
		for (depth = 1; depth <= 2; depth++) {
			one(argv[1], list, "landscape", kind, 1280, 720, depth, 0, 160 * depth);
			one(argv[1], list, "portrait", kind, 720, 1280, depth, 1 + (depth == 2), 96 * depth);
		}
		for (i = 0; i < (int)(sizeof(small) / sizeof(small[0])); i++) {
			snprintf(shape, sizeof(shape), "small%d", i);
			one(argv[1], list, shape, kind, small[i][0], small[i][1], small[i][2], 0, small[i][3]);
		}
	}
	return (fclose(list) != 0);
}
