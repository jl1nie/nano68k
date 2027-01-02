/*
 * The picture as text, docs/host/README.md. No system calls: fbshot.c on the target, fbshot-test.c on the host.
 */
#ifndef FBPACK_H
#define FBPACK_H

#define FBPACK_LINE	512		/* the longest line: 2048 pixels of 2 bits */
#define FBPACK_CHUNK	4096		/* text handed out at a time, at most */
#define FBPACK_COLUMNS	76

static struct {
	void (*put)(const char *, int);
	char text[FBPACK_CHUNK];
	int used;
	unsigned int bits;		/* of the base64 group being filled */
	int have, column;
} fbp;

static void
fbpack_flush(void)
{

	if (fbp.used > 0)
		(*fbp.put)(fbp.text, fbp.used);
	fbp.used = 0;
}

static void
fbpack_char(int c)
{

	fbp.text[fbp.used++] = c;
	if (fbp.used == FBPACK_CHUNK)
		fbpack_flush();
}

static void
fbpack_text(const char *s)
{

	while (*s)
		fbpack_char(*s++);
}

static void
fbpack_number(unsigned int n, unsigned int base, int digits)
{
	char s[12];
	int i = sizeof(s) - 1;

	s[i] = 0;
	do {
		s[--i] = "0123456789abcdef"[n % base];
		n /= base;
		digits--;
	} while (n != 0 || digits > 0);
	fbpack_text(s + i);
}

/* The base64 group: `chars` characters of it, padded to four. */
static void
fbpack_group(int chars)
{
	static const char digit[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
	int i;

	for (i = 0; i < 4; i++)
		fbpack_char(i < chars ? digit[fbp.bits >> (18 - 6 * i) & 63] : '=');
	fbp.have = 0;
	fbp.bits = 0;
	if ((fbp.column += 4) == FBPACK_COLUMNS) {
		fbpack_char('\n');
		fbp.column = 0;
	}
}

static void
fbpack_byte(unsigned int b)
{

	fbp.bits |= (b & 255) << (16 - 8 * fbp.have);
	if (++fbp.have == 3)
		fbpack_group(4);
}

/* PackBits of one line: runs of 3 and more, everything else as it is. */
static void
fbpack_bits(const unsigned char *line, int len)
{
	int i, j, run;

	for (i = 0; i < len; i = j) {
		for (run = 1; run < 128 && i + run < len && line[i + run] == line[i]; run++)
			;
		j = i + run;
		if (run >= 3) {
			fbpack_byte(257 - run);
			fbpack_byte(line[i]);
			continue;
		}
		while (j < len && j - i < 128 && !(j + 2 < len && line[j] == line[j + 1] && line[j] == line[j + 2]))
			j++;
		fbpack_byte(j - i - 1);
		for (run = i; run < j; run++)
			fbpack_byte(line[run]);
	}
}

/*
 * The whole picture: height lines of width * depth / 8 bytes, stride bytes apart. mem is aligned to 4, stride is a
 * multiple of 4 and the line at most FBPACK_LINE. The text goes to put() in pieces.
 */
static void
fbpack(const unsigned char *mem, int width, int height, int depth, int turn, int stride,
    void (*put)(const char *, int))
{
	static const int above[] = { 0, 1, 2, 4 };
	static unsigned int zero[FBPACK_LINE / 4], mixed[FBPACK_LINE / 4], table[256];
	const unsigned int *line, *ref, *best_ref;
	const unsigned char *bytes;
	int len = width * depth / 8, longs = (len + 3) / 4;
	int y, i, k, n, count, best, p;
	unsigned int c, crc = 0xffffffff;

	for (i = 0; i < 256; i++) {
		for (c = i, k = 0; k < 8; k++)
			c = c >> 1 ^ (c & 1 ? 0xedb88320 : 0);
		table[i] = c;
	}
	fbp.put = put;
	fbp.used = fbp.have = fbp.column = 0;
	fbp.bits = 0;
	fbpack_text("\nFBSHOT1 ");	/* a prompt may stand in the line */
	fbpack_number(width, 10, 1);
	fbpack_char(' ');
	fbpack_number(height, 10, 1);
	fbpack_char(' ');
	fbpack_number(depth, 10, 1);
	fbpack_char(' ');
	fbpack_number(turn, 10, 1);
	fbpack_char('\n');
	for (y = 0; y < height; y++) {
		line = (const unsigned int *)(mem + y * stride);
		bytes = (const unsigned char *)line;
		for (i = 0; i < len; i++)
			crc = table[(crc ^ bytes[i]) & 255] ^ crc >> 8;
		/* The line above, of those allowed, from which the fewest longs differ. */
		p = 0;
		best = longs + 1;
		best_ref = zero;
		for (k = 0; k < 4 && above[k] <= y && best > 0; k++) {
			ref = above[k] ? (const unsigned int *)(mem + (y - above[k]) * stride) : zero;
			for (count = 0, i = 0; i < longs && count < best; i++)
				count += line[i] != ref[i];
			if (count < best) {
				best = count;
				best_ref = ref;
				p = above[k];
			}
		}
		fbpack_byte(p);
		if (best == 0) {		/* all zero after XOR: no need to look */
			for (i = len; i > 0; i -= n) {
				n = i < 128 ? i : 128;
				if (n >= 3) {
					fbpack_byte(257 - n);
					fbpack_byte(0);
				} else {
					fbpack_byte(n - 1);
					for (k = 0; k < n; k++)
						fbpack_byte(0);
				}
			}
			continue;
		}
		for (i = 0; i < longs; i++)
			mixed[i] = line[i] ^ best_ref[i];
		fbpack_bits((const unsigned char *)mixed, len);
	}
	if (fbp.have > 0)
		fbpack_group(fbp.have + 1);
	if (fbp.column > 0)
		fbpack_char('\n');
	fbpack_text("FBEND ");
	fbpack_number((unsigned int)(len * height), 10, 1);
	fbpack_char(' ');
	fbpack_number(~crc, 16, 8);
	fbpack_char('\n');
	fbpack_flush();
}

#endif
