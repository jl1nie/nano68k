/*
 * Host test of files/hidkbd.h: the layouts, and records turned into console characters and X events, against a simple
 * model with random records. Run by scripts/check-keyboard.sh. Usage: hidkbd-test [SEED [STEPS]]
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "hidkbd.h"

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "FAIL %s:%d: %s (seed %u, step %d)\n", __FILE__, __LINE__, #x, seed, step); \
    exit(1); } } while (0)

static unsigned seed = 1;
static int step;

static int
roll(int n)
{

	return (rand_r(&seed) % n);
}

/* ---- the layouts as written down here, independent of the header ---- */

struct key { int code; int plain, shift; };

static const struct key common[] = {
	{ 0x28, '\r', '\r' }, { 0x29, 27, 27 }, { 0x2a, 127, 127 }, { 0x2b, '\t', '\t' }, { 0x2c, ' ', ' ' },
	{ 0x4c, 127, 127 }, { 0x54, '/', '/' }, { 0x55, '*', '*' }, { 0x56, '-', '-' }, { 0x57, '+', '+' },
	{ 0x58, '\r', '\r' }, { 0x59, '1', '1' }, { 0x5a, '2', '2' }, { 0x5b, '3', '3' }, { 0x5c, '4', '4' },
	{ 0x5d, '5', '5' }, { 0x5e, '6', '6' }, { 0x5f, '7', '7' }, { 0x60, '8', '8' }, { 0x61, '9', '9' },
	{ 0x62, '0', '0' }, { 0x63, '.', '.' }, { 0x64, '\\', '|' }, { 0, 0, 0 }
};
static const struct key us_keys[] = {
	{ 0x1e, '1', '!' }, { 0x1f, '2', '@' }, { 0x20, '3', '#' }, { 0x21, '4', '$' }, { 0x22, '5', '%' },
	{ 0x23, '6', '^' }, { 0x24, '7', '&' }, { 0x25, '8', '*' }, { 0x26, '9', '(' }, { 0x27, '0', ')' },
	{ 0x2d, '-', '_' }, { 0x2e, '=', '+' }, { 0x2f, '[', '{' }, { 0x30, ']', '}' }, { 0x31, '\\', '|' },
	{ 0x32, '\\', '|' }, { 0x33, ';', ':' }, { 0x34, '\'', '"' }, { 0x35, '`', '~' }, { 0x36, ',', '<' },
	{ 0x37, '.', '>' }, { 0x38, '/', '?' }, { 0, 0, 0 }
};
static const struct key jp_keys[] = {
	{ 0x1e, '1', '!' }, { 0x1f, '2', '"' }, { 0x20, '3', '#' }, { 0x21, '4', '$' }, { 0x22, '5', '%' },
	{ 0x23, '6', '&' }, { 0x24, '7', '\'' }, { 0x25, '8', '(' }, { 0x26, '9', ')' }, { 0x27, '0', 0 },
	{ 0x2d, '-', '=' }, { 0x2e, '^', '~' }, { 0x2f, '@', '`' }, { 0x30, '[', '{' }, { 0x31, ']', '}' },
	{ 0x32, ']', '}' }, { 0x33, ';', '+' }, { 0x34, ':', '*' }, { 0x36, ',', '<' }, { 0x37, '.', '>' },
	{ 0x38, '/', '?' }, { 0x87, '\\', '_' }, { 0x89, '\\', '|' }, { 0, 0, 0 }
};

/* Character of a key without Control and Caps Lock; -1 none. */
static int
expected(int layout, int code, int shift)
{
	const struct key *k;

	if (code >= 4 && code <= 29)
		return ((shift ? 'A' : 'a') + code - 4);
	for (k = common; k->code != 0; k++)
		if (k->code == code)
			return (shift ? k->shift : k->plain);
	for (k = layout == HID_JP ? jp_keys : us_keys; k->code != 0; k++)
		if (k->code == code) {
			int c = shift ? k->shift : k->plain;

			return (c != 0 ? c : -1);
		}
	return (-1);
}

/* ---- the model: what each socket holds ---- */

static unsigned char m_key[2][256], m_mods[2], m_buttons[2];

static int
m_down(int code)
{

	if (code >= 0xe0 && code <= 0xe7)
		return (((m_mods[0] | m_mods[1]) >> (code - 0xe0) & 1) | m_key[0][code] | m_key[1][code]);
	return (m_key[0][code] | m_key[1][code]);
}

static const int pool[] = {
	0x04, 0x05, 0x06, 0x10, 0x1d, 0x1e, 0x1f, 0x23, 0x27, 0x28, 0x2a, 0x2c, 0x2d, 0x2e, 0x2f, 0x30, 0x31, 0x32,
	0x33, 0x34, 0x35, 0x38, 0x39, 0x39, 0x3a, 0x49, 0x4c, 0x4f, 0x50, 0x51, 0x52, 0x54, 0x62, 0x64, 0x87, 0x89,
	0x8a, 0xa0
};

struct rec { unsigned long head, data; int type, sock, rollover, keys[6], wheel, dx, dy, mods, buttons; };

/* A random record, built from the socket's last state. */
static struct rec
random_record(void)
{
	struct rec r;
	int i, j, n = 0;

	memset(&r, 0, sizeof(r));
	r.sock = roll(4) == 0;
	if (roll(6) == 0) {			/* mouse */
		r.type = 2;
		r.buttons = roll(8);
		r.wheel = roll(10) == 0 ? roll(256) - 128 : roll(7) - 3;
		r.dx = roll(65536) - 32768;
		r.dy = roll(201) - 100;
		r.head = (unsigned long)(r.wheel & 255) << 24 | r.buttons << 8 | r.sock << 4 | 2;
		r.data = (unsigned long)(r.dx & 0xffff) << 16 | (r.dy & 0xffff);
		return (r);
	}
	r.type = 1;
	r.mods = roll(3) == 0 ? roll(256) : roll(3) == 0 ? 0 : m_mods[r.sock];
	for (i = 0; i < 256; i++)
		if (m_key[r.sock][i] && roll(3) != 0 && n < 6)
			r.keys[n++] = i;
	while (n < 6 && roll(3) == 0)
		r.keys[n++] = pool[roll(sizeof(pool) / sizeof(pool[0]))];
	for (i = 5; i > 0; i--) {		/* any order */
		j = roll(i + 1);
		n = r.keys[i]; r.keys[i] = r.keys[j]; r.keys[j] = n;
	}
	if (roll(15) == 0) {
		r.rollover = 1;
		r.keys[roll(6)] = 1 + roll(3);
	}
	r.head = (unsigned long)r.keys[0] << 24 | (unsigned long)r.keys[1] << 16 | r.mods << 8 | r.sock << 4 | 1;
	r.data = (unsigned long)r.keys[2] << 24 | (unsigned long)r.keys[3] << 16 | r.keys[4] << 8 | r.keys[5];
	return (r);
}

/*
 * The model takes the record. presses gets the newly pressed keys other than modifiers, in the record's order; released
 * gets one flag for each key that is no longer down.
 */
static int
m_record(const struct rec *r, int *presses, unsigned char *released)
{
	unsigned char before[256];
	int i, code, n = 0;

	for (code = 0; code < 256; code++)
		before[code] = m_down(code);
	if (r->type == 2)
		m_buttons[r->sock] = r->buttons;
	else if (!r->rollover) {
		memset(m_key[r->sock], 0, 256);
		for (i = 0; i < 6; i++)
			if (r->keys[i] != 0)
				m_key[r->sock][r->keys[i]] = 1;
		m_mods[r->sock] = r->mods;
	}
	for (code = 0; code < 256; code++)
		released[code] = before[code] && !m_down(code);
	for (i = 0; r->type == 1 && !r->rollover && i < 6; i++) {
		code = r->keys[i];
		if (code != 0 && !before[code] && m_down(code)) {
			before[code] = 1;
			presses[n++] = code;
		}
	}
	return (n);
}

static void
m_clear(void)
{

	memset(m_key, 0, sizeof(m_key));
	m_mods[0] = m_mods[1] = m_buttons[0] = m_buttons[1] = 0;
}

/* ---- hid_record ---- */

static void
test_changes(int steps)
{
	struct hid_state s;
	struct hid_change c[HID_MAXCHANGES];
	unsigned char released[256], now[256];
	int presses[6], i, n, code, np, phase, class, next;
	struct rec r;

	memset(&s, 0, sizeof(s));
	m_clear();
	for (step = 0; step < steps; step++) {
		for (code = 0; code < 256; code++)
			now[code] = m_down(code);
		r = random_record();
		np = m_record(&r, presses, released);
		n = hid_record(&s, r.head, r.data, c);
		for (i = phase = next = 0; i < n; i++) {
			code = c[i].code;
			/* releases of keys, of modifiers, presses of modifiers, of keys */
			class = !c[i].press ? hid_ismod(code) : 2 + !hid_ismod(code);
			CHECK(class >= phase);
			phase = class;
			CHECK(now[code] != c[i].press);
			now[code] = c[i].press;
			if (class == 3) {
				CHECK(next < np && presses[next] == code);
				next++;
			}
		}
		for (code = 0; code < 256; code++) {
			CHECK(now[code] == m_down(code));
			CHECK(hid_down(&s, code) == m_down(code));
		}
		CHECK(hid_xbuttons(&s) == (((m_buttons[0] | m_buttons[1]) & 1) | (((m_buttons[0] | m_buttons[1]) & 4) ? 2 : 0) |
		    (((m_buttons[0] | m_buttons[1]) & 2) ? 4 : 0)));
	}
}

/* ---- the console ---- */

static int
m_chars(int layout, int code, int caps, unsigned char *out)
{
	int shift = m_down(0xe1) || m_down(0xe5), ctrl = m_down(0xe0) || m_down(0xe4), c;

	if (code >= 0x4f && code <= 0x52) {
		out[0] = 27;
		out[1] = '[';
		out[2] = code == 0x52 ? 'A' : code == 0x51 ? 'B' : code == 0x4f ? 'C' : 'D';
		return (3);
	}
	if (code >= 4 && code <= 29 && caps)
		shift = !shift;
	if ((c = expected(layout, code, shift)) < 0)
		return (0);
	/* Control: not on Enter, Escape, Backspace, Tab, Delete or the keypad. */
	if (ctrl && !(code >= 0x28 && code <= 0x2b) && code != 0x4c && !(code >= 0x54 && code <= 0x63)) {
		if (c >= 0x40 && c <= 0x7e)
			c &= 31;
		else if (c == ' ')
			c = 0;
		else if (c == '?')
			c = 127;
	}
	out[0] = c;
	return (1);
}

static void
test_console(int layout, int steps)
{
	struct hid_tty t;
	unsigned char out[32], want[64], released[256];
	int presses[6], i, n, np, len, w, started, want_started, caps = 0, repeat = 0, open = 0;
	struct rec r;

	memset(&t, 0, sizeof(t));
	m_clear();
	for (step = 0; step < steps; step++) {
		if (roll(25) == 0) {
			open = !open;
			repeat = 0;
			hid_tty_open(&t, open);
		}
		if (roll(5) == 0) {		/* the timer */
			n = hid_tty_repeat(&t, layout, out);
			w = repeat != 0 && !open ? m_chars(layout, repeat, caps, want) : 0;
			CHECK(n == w && memcmp(out, want, n) == 0);
		}
		r = random_record();
		np = m_record(&r, presses, released);
		started = hid_tty_record(&t, layout, r.head, r.data, out, &n);
		w = want_started = 0;
		if (!open) {
			if (repeat != 0 && released[repeat])
				repeat = 0;
			for (i = 0; i < np; i++) {
				if (presses[i] >= 0xe0 && presses[i] <= 0xe7)
					continue;
				repeat = 0;
				if (presses[i] == 0x39) {
					caps = !caps;
					continue;
				}
				len = m_chars(layout, presses[i], caps, want + w);
				w += len;
				if (len != 0) {
					repeat = presses[i];
					want_started = 1;
				}
			}
		}
		CHECK(n == w && memcmp(out, want, n) == 0);
		CHECK(t.repeat == repeat);
		CHECK(started == (want_started && repeat != 0));
	}
}

/* ---- X events ---- */

static unsigned char x_key[HID_XKEYS];
static int x_buttons, x_dx, x_dy, x_up, x_down;

static void
sink_key(int index, int up)
{

	CHECK(index >= 0 && index < HID_XKEYS);
	CHECK(x_key[index] == up);		/* no press of a key that is down, no release of one that is up */
	x_key[index] = !up;
}

static void
sink_mouse(int buttons, int dx, int dy)
{

	CHECK((buttons & ~31) == 0);
	x_up += (buttons & 8) && !(x_buttons & 8);
	x_down += (buttons & 16) && !(x_buttons & 16);
	x_buttons = buttons;
	x_dx += dx;
	x_dy += dy;
}

static void
test_x(int steps)
{
	static const struct hid_sink sink = { sink_key, sink_mouse };
	struct hid_state s;
	unsigned char released[256];
	int presses[6], i, code, b, up, down;
	struct rec r;

	memset(&s, 0, sizeof(s));
	memset(x_key, 0, sizeof(x_key));
	x_buttons = 0;
	m_clear();
	for (step = 0; step < steps; step++) {
		if (roll(40) == 0) {		/* the device is closed or lost */
			hid_x_release(&s, &sink);
			m_clear();
			for (i = 0; i < HID_XKEYS; i++)
				CHECK(x_key[i] == 0);
			CHECK(x_buttons == 0);
		}
		r = random_record();
		(void)m_record(&r, presses, released);
		x_dx = x_dy = x_up = x_down = 0;
		hid_x_record(&s, r.head, r.data, &sink);
		for (code = 0; code < 256; code++) {
			i = code < 0x8c ? code : code >= 0xe0 && code <= 0xe7 ? 0x8c + code - 0xe0 : -1;
			if (i >= 0)
				CHECK(x_key[i] == m_down(code));
		}
		b = m_buttons[0] | m_buttons[1];
		CHECK(x_buttons == ((b & 1) | (b & 4 ? 2 : 0) | (b & 2 ? 4 : 0)));
		up = r.type == 2 && r.wheel > 0 ? (r.wheel > 16 ? 16 : r.wheel) : 0;
		down = r.type == 2 && r.wheel < 0 ? (r.wheel < -16 ? 16 : -r.wheel) : 0;
		CHECK(x_up == up && x_down == down);
		CHECK(x_dx == (r.type == 2 ? r.dx : 0) && x_dy == (r.type == 2 ? r.dy : 0));
	}
}

/* ---- the tables, every key and every character ---- */

static void
test_tables(void)
{
	struct hid_tty t;
	unsigned char out[3], typed[128], seen[128];
	int layout, code, shift, c, n, i;
	unsigned long sym;

	for (layout = HID_US; layout <= HID_JP; layout++) {
		memset(typed, 0, sizeof(typed));
		memset(seen, 0, sizeof(seen));
		for (code = 0; code < 256; code++)
			for (shift = 0; shift < 2; shift++) {
				step = layout * 10000 + code * 10 + shift;
				memset(&t, 0, sizeof(t));
				if (shift)
					t.keys.down[0][0xe1 >> 3] |= 1 << (0xe1 & 7);
				n = hid_chars(&t, layout, code, out);
				c = code >= 0x4f && code <= 0x52 ? -2 : expected(layout, code, shift);
				CHECK(c == -2 ? n == 3 : c < 0 ? n == 0 : n == 1 && out[0] == c);
				if (n == 1 && out[0] < 128)
					typed[out[0]] = 1;
				/* X has the same printable characters on the same keys. */
				if (hid_xindex(code) < 0)
					continue;
				sym = hid_keysym(layout, hid_xindex(code), shift);
				if (code >= 0x54 && code <= 0x63)
					continue;	/* keypad keysyms */
				if (sym >= 32 && sym < 127) {
					CHECK((int)sym == c);
					seen[sym] = 1;
				} else
					CHECK(c < 32 || c == 127);
			}
		for (c = 32; c < 127; c++) {
			step = layout * 1000 + c;
			CHECK(typed[c]);
			CHECK(seen[c]);
		}
	}
	/* The keys with names. */
	for (i = 0; i < 8; i++) {
		static const unsigned mod[8] = { 0xffe3, 0xffe1, 0xffe9, 0xffeb, 0xffe4, 0xffe2, 0xffea, 0xffec };

		CHECK(hid_keysym(HID_US, hid_xindex(0xe0 + i), 0) == mod[i]);
	}
	CHECK(hid_keysym(HID_US, 0x28, 0) == 0xff0d && hid_keysym(HID_US, 0x2a, 0) == 0xff08);
	CHECK(hid_keysym(HID_US, 0x4c, 0) == 0xffff && hid_keysym(HID_US, 0x52, 0) == 0xff52);
	CHECK(hid_keysym(HID_US, 0x3a, 0) == 0xffbe && hid_keysym(HID_US, 0x45, 0) == 0xffc9);
	CHECK(hid_keysym(HID_US, 0x39, 0) == 0xffe5);
	CHECK(hid_keysym(HID_JP, 0x35, 0) == 0xff2a && hid_keysym(HID_JP, 0x88, 0) == 0xff27);
	CHECK(hid_keysym(HID_JP, 0x8a, 0) == 0xff23 && hid_keysym(HID_JP, 0x8b, 0) == 0xff22);
}

/* A few things said directly. */
static void
test_examples(void)
{
	struct hid_tty t;
	unsigned char out[32];
	int n;

	step = 0;
	memset(&t, 0, sizeof(t));
	/* Control-C: left Control and c. */
	(void)hid_tty_record(&t, HID_US, 0x06000101, 0, out, &n);
	CHECK(n == 1 && out[0] == 3);
	/* Arrow up, held over an open and a close: nothing; released and pressed again: ESC [ A. */
	(void)hid_tty_record(&t, HID_US, 0x52000001, 0, out, &n);
	hid_tty_open(&t, 1);
	CHECK(hid_tty_repeat(&t, HID_US, out) == 0);
	hid_tty_open(&t, 0);
	CHECK(hid_tty_repeat(&t, HID_US, out) == 0);
	(void)hid_tty_record(&t, HID_US, 0x52000001, 0, out, &n);
	CHECK(n == 0);
	(void)hid_tty_record(&t, HID_US, 0x00000001, 0, out, &n);
	CHECK(hid_tty_record(&t, HID_US, 0x52000001, 0, out, &n) == 1);
	CHECK(n == 3 && memcmp(out, "\033[A", 3) == 0);
	CHECK(hid_tty_repeat(&t, HID_US, out) == 3);
}

int
main(int argc, char **argv)
{
	unsigned first;
	int steps;

	if (argc > 1)
		seed = strtoul(argv[1], NULL, 0);
	first = seed;
	steps = argc > 2 ? atoi(argv[2]) : 200000;
	test_tables();
	test_examples();
	test_changes(steps);
	test_console(HID_US, steps);
	test_console(HID_JP, steps);
	test_x(steps);
	printf("PASS hidkbd, seed %u, %d records each\n", first, steps);
	return (0);
}
