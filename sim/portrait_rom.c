/*
 * Boot ROM for the board test of the portrait display (docs/video/portrait.md, acceptance 6).
 * Shows an upright 720x1280 picture, 12 s each: clockwise and counterclockwise, with two bits and with one.
 * Meanwhile a box moves and memory is written, read and compared without a pause: HDMI once failed only under such load.
 * Build: scripts/portrait-rom.sh. With -DHOST it writes the pictures as PGM files instead.
 */
typedef unsigned int u32; typedef unsigned short u16; typedef unsigned char u8;
#ifdef HOST
#include <stdio.h>
static u32 ram[0x200000];
#define FB(n)	(ram + (n) * 0x10000)
#else
#define FB(n)	((volatile u32 *)(0x100000 + (n) * 0x40000))
#define REG(a)	(*(volatile u16 *)(a))
#define CYCLES	(*(volatile u32 *)0x40010000)
#endif
#define W 720
#define H 1280

static const char letters[] = " 0123456789ABCDEGHIKLMNOPRTUWX:FS";
static const u8 glyph[][7] = {		/* 5x7, bit 4 is the left column */
	{0,0,0,0,0,0,0}, {14,17,19,21,25,17,14}, {4,12,4,4,4,4,14}, {14,17,1,2,4,8,31}, {31,2,4,2,1,17,14},
	{2,6,10,18,31,2,2}, {31,16,30,1,1,17,14}, {6,8,16,30,17,17,14}, {31,1,2,4,8,8,8}, {14,17,17,14,17,17,14},
	{14,17,17,15,1,2,12}, {14,17,17,31,17,17,17}, {30,17,17,30,17,17,30}, {14,17,16,16,16,17,14}, {30,17,17,17,17,17,30},
	{31,16,16,30,16,16,31}, {14,17,16,23,17,17,15}, {17,17,17,31,17,17,17}, {14,4,4,4,4,4,14}, {17,18,20,24,20,18,17},
	{16,16,16,16,16,16,31}, {17,27,21,21,17,17,17}, {17,25,21,19,17,17,17}, {14,17,17,17,17,17,14}, {30,17,17,30,16,16,16},
	{30,17,17,30,20,18,17}, {31,4,4,4,4,4,4}, {17,17,17,17,17,17,14}, {17,17,17,21,21,27,17}, {17,17,10,4,10,17,17},
	{0,4,0,0,0,4,0}, {31,16,16,30,16,16,16}, {15,16,16,14,1,1,30},
};

static void dot(volatile u32 *fb, int two, int u, int v, int c)
{
	u32 s;
	if (two) { fb += v * 48 + (u >> 4); s = 30 - 2 * (u & 15); *fb = (*fb & ~(3u << s)) | ((u32)c << s); }
	else { fb += v * 24 + (u >> 5); s = 31 - (u & 31); *fb = (*fb & ~(1u << s)) | ((u32)(c > 1) << s); }
}
static void box(volatile u32 *fb, int two, int u, int v, int w, int h, int c)
{
	int i, j;
	for (j = 0; j < h; j++) for (i = 0; i < w; i++) dot(fb, two, u + i, v + j, c);
}
static void text(volatile u32 *fb, int two, int u, int v, int size, const char *s)
{
	int i, x, y;
	for (; *s; s++, u += 6 * size) {
		for (i = 0; letters[i] && letters[i] != *s; i++) ;
		for (y = 0; y < 7; y++) for (x = 0; x < 5; x++)
			if (glyph[i][y] >> (4 - x) & 1) box(fb, two, u + x * size, v + y * size, size, size, 3);
	}
}
static void picture(volatile u32 *fb, int turn, int two)
{
	int i, j;
	for (i = 0; i < H * (two ? 48 : 24); i++) fb[i] = 0;
	box(fb, two, 0, 0, W, 1, 3); box(fb, two, 0, H - 1, W, 1, 3);		/* the outermost pixels, one wide */
	box(fb, two, 0, 0, 1, H, 3); box(fb, two, W - 1, 0, 1, H, 3);
	for (i = 0; i < 90; i++) box(fb, two, 360 - i, 20 + i, 2 * i + 1, 1, 3);	/* arrow up */
	box(fb, two, 330, 110, 61, 70, 3);
	text(fb, two, 297, 200, 8, "TOP");
	text(fb, two, 12, 600, 6, "LEFT");
	text(fb, two, 536, 600, 6, "RIGHT");
	text(fb, two, 255, 1200, 6, "BOTTOM");
	text(fb, two, 108, 300, 6, "720X1280 PIXEL");
	text(fb, two, 108, 370, 6, turn == 1 ? "TURN 1:" : "TURN 2:");
	text(fb, two, 108, 430, 6, turn == 1 ? "CLOCKWISE" : "COUNTERCLOCK");
	text(fb, two, 396, 370, 6, two ? "2 BIT" : "1 BIT");
	for (i = 0; i < 4; i++) box(fb, two, 120 + i * 120, 760, 120, 100, i);
	box(fb, two, 119, 759, 482, 1, 3); box(fb, two, 119, 860, 482, 1, 3);
	for (j = 0; j < 120; j++) for (i = 0; i < 120; i++) {			/* one pixel patterns */
		dot(fb, two, 120 + i, 900 + j, i & 1 ? 3 : 0);
		dot(fb, two, 300 + i, 900 + j, j & 1 ? 3 : 0);
		dot(fb, two, 480 + i, 900 + j, (i ^ j) & 1 ? 3 : 0);
	}
	for (i = 0; i < 100; i++) { dot(fb, two, 5 + i, 5 + i, 3); dot(fb, two, W - 6 - i, 5 + i, 3); }
	for (j = -60; j <= 60; j++) for (i = -60; i <= 60; i++)			/* a circle must look round */
		if (i * i + j * j <= 3600 && i * i + j * j >= 3000) dot(fb, two, 360 + i, 1100 + j, 3);
}
#ifdef HOST
int main(void)
{
	static const int level[4] = {0, 0x55, 0xaa, 0xff};
	int n, u, v; char name[20]; FILE *f;
	for (n = 0; n < 4; n++) {
		int two = n < 2; volatile u32 *fb = FB(n);
		picture(fb, (n & 1) + 1, two);
		sprintf(name, "picture%d.pgm", n); f = fopen(name, "wb"); fprintf(f, "P5 %d %d 255\n", W, H);
		for (v = 0; v < H; v++) for (u = 0; u < W; u++)
			fputc(level[two ? fb[v * 48 + u / 16] >> (30 - 2 * (u % 16)) & 3 : 3 * (fb[v * 24 + u / 32] >> (31 - u % 32) & 1)], f);
		fclose(f);
	}
	return 0;
}
#else
static void wait(u32 n) { u32 t = CYCLES; while (CYCLES - t < n) ; }
static void say(const char *s) { for (; *s; s++) { REG(0x40020000) = *s; wait(2000); } }
#define errors	(*(volatile u32 *)0x8000)		/* the ROM has no data section */
/* Box 60 wide runs to and fro below the text; between its steps 32 KB of memory are tested. */
static void busy(volatile u32 *fb, int two, u32 n)
{
	static const u32 seed = 0x9e3779b9;
	u32 t = CYCLES, x = seed, y; int at = 20, by = 4; volatile u32 *p, *from = (u32 *)0x400000, *end = (u32 *)0x780000;
	box(fb, two, at, 500, 60, 60, 3);
	while (CYCLES - t < n) {
		box(fb, two, by > 0 ? at : at + 56, 500, 4, 60, 0);
		at += by;
		box(fb, two, by > 0 ? at + 56 : at, 500, 4, 60, 3);
		if (at >= 640 || at <= 20) by = -by;
		for (y = x, p = from; p < from + 8192; p++) { *p = x; x = (x << 5) - x + 0x1234567; }
		for (p = from; p < from + 8192; p++) { if (*p != y) errors++; y = (y << 5) - y + 0x1234567; }
		if ((from += 8192) >= end) from = (u32 *)0x400000;
	}
	box(fb, two, at, 500, 60, 60, 0);
}
void run(void)
{
	int n;
	errors = 0;
	say("\r\nportrait test "); say(REG(0x40040004) & 2 ? "can turn" : "CANNOT TURN");
	for (n = 0; n < 4; n++) picture(FB(n), (n & 1) + 1, n < 2);
	for (;;) for (n = 0; n < 4; n++) {
		REG(0x40040000) = 0; wait(1000);
		REG(0x40040002) = (0x100000 + n * 0x40000) / 128;
		REG(0x40040000) = 1 | (n < 2 ? 4 : 0) | ((n & 1) + 1) << 3;
		REG(0x40000006) = n + 1;
		say(n & 1 ? "\r\nturn 2 " : "\r\nturn 1 "); say(n < 2 ? "2 bits" : "1 bit");
		busy(FB(n), n < 2, 12 * CLOCK);
		say(REG(0x40040004) & 1 ? " UNDERRUN" : " ok"); if (errors) say(" MEMORY ERROR");
	}
}
#endif
