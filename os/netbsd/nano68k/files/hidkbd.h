/*
 * Keyboard and mouse records (docs/system/input138.md) turned into characters or into X events. One file for the kernel's
 * input.c, the X server's nano.c and hidkbd-test.c. No includes; each includer uses only its part.
 */
#ifndef _HIDKBD_H_
#define _HIDKBD_H_

#define HID_US		0
#define HID_JP		1

#define HID_SOCKETS	2
#define HID_MAXCHANGES	32		/* more than one record can change */
#define HID_CAPS	0x39
#define HID_LCTRL	0xe0		/* the eight modifiers, e0 to e7 */
#define HID_LSHIFT	0xe1
#define HID_RCTRL	0xe4
#define HID_RSHIFT	0xe5

/* What is held. A key is down if it is down at either socket. */
struct hid_state {
	unsigned char down[HID_SOCKETS][32];	/* a bit for each HID usage */
	unsigned char buttons[HID_SOCKETS];	/* HID bits: 1 left, 2 right, 4 middle */
};

struct hid_change {
	unsigned char code, press;
};

static __inline int
hid_down(const struct hid_state *s, int code)
{

	return ((s->down[0][code >> 3] | s->down[1][code >> 3]) >> (code & 7) & 1);
}

static __inline int
hid_bit(const unsigned char *map, int code)
{

	return (map[code >> 3] >> (code & 7) & 1);
}

static __inline int
hid_ismod(int code)
{

	return (code >= 0xe0 && code <= 0xe7);
}

/*
 * One record, HEAD and DATA, changes the state. c gets the keys that changed: releases first, modifiers last among them,
 * then presses, modifiers first, keys in the order of the record. Returns their number. A record with the rollover codes
 * 1 to 3 says nothing about the keys and is ignored.
 */
static __inline int
hid_record(struct hid_state *s, unsigned long head, unsigned long data, struct hid_change *c)
{
	unsigned char key[6], now[32], old[32], other;
	int sock = head >> 4 & 1, i, code, n = 0;

	if ((head & 3) == 2) {
		s->buttons[sock] = head >> 8 & 7;
		return (0);
	}
	if ((head & 3) != 1)
		return (0);
	key[0] = head >> 24;
	key[1] = head >> 16;
	for (i = 2; i < 6; i++)
		key[i] = data >> (40 - 8 * i);
	for (i = 0; i < 6; i++)
		if (key[i] >= 1 && key[i] <= 3)
			return (0);
	for (i = 0; i < 32; i++)
		now[i] = 0;
	now[0xe0 >> 3] = head >> 8;
	for (i = 0; i < 6; i++)
		if (key[i] != 0)
			now[key[i] >> 3] |= 1 << (key[i] & 7);
	for (i = 0; i < 32; i++) {
		other = s->down[!sock][i];
		old[i] = s->down[sock][i] | other;
		s->down[sock][i] = now[i];
		now[i] |= other;
	}
	/* Releases: keys, then modifiers. */
	for (i = 0; i < 32; i++) {
		if (i == 0xe0 >> 3 || !(old[i] & ~now[i]))
			continue;
		for (code = 8 * i; code < 8 * i + 8; code++)
			if (hid_bit(old, code) && !hid_bit(now, code) && n < HID_MAXCHANGES) {
				c[n].code = code;
				c[n++].press = 0;
			}
	}
	for (code = 0xe0; code < 0xe8; code++)
		if (hid_bit(old, code) && !hid_bit(now, code) && n < HID_MAXCHANGES) {
			c[n].code = code;
			c[n++].press = 0;
		}
	/* Presses: modifiers, then keys. */
	for (code = 0xe0; code < 0xe8; code++)
		if (!hid_bit(old, code) && hid_bit(now, code) && n < HID_MAXCHANGES) {
			c[n].code = code;
			c[n++].press = 1;
		}
	for (i = 0; i < 6; i++) {
		code = key[i];
		if (code != 0 && !hid_ismod(code) && !hid_bit(old, code) && n < HID_MAXCHANGES) {
			old[code >> 3] |= 1 << (code & 7);	/* once only */
			c[n].code = code;
			c[n++].press = 1;
		}
	}
	return (n);
}

/* ---- layouts: the printable keys, plain and shifted; 0 is no character ---- */

static __inline int
hid_printable(int layout, int code, int shift)
{
	/* Usages 1e to 38, from the digit 1 to the slash. Enter to Tab (28 to 2b) are not printable. */
	static const char us[2][28] = {
		"1234567890\0\0\0\0 -=[]\\\\;'`,./",
		"!@#$%^&*()\0\0\0\0 _+{}||:\"~<>?",
	};
	static const char jp[2][28] = {
		"1234567890\0\0\0\0 -^@[]];:\0,./",
		"!\"#$%&'()\0\0\0\0\0 =~`{}}+*\0<>?",
	};
	shift = shift != 0;
	if (code >= 0x04 && code <= 0x1d)
		return ((shift ? 'A' : 'a') + code - 0x04);
	if (code >= 0x1e && code <= 0x38) {
		return ((layout == HID_JP ? jp : us)[shift][code - 0x1e]);
	}
	if (code == 0x64)		/* the key beside the left Shift of ISO keyboards */
		return (shift ? '|' : '\\');
	if (layout == HID_JP && code == 0x87)	/* Ro */
		return (shift ? '_' : '\\');
	if (layout == HID_JP && code == 0x89)	/* Yen */
		return (shift ? '|' : '\\');
	return (0);
}

/* The keypad, 54 to 63; Num Lock is not followed. */
static __inline int
hid_keypad(int code)
{
	static const char pad[] = "/*-+\r1234567890.";

	return (code >= 0x54 && code <= 0x63 ? pad[code - 0x54] : 0);
}

/* ---- typing on the console ---- */

struct hid_tty {
	struct hid_state keys;
	unsigned char open;		/* a program reads the records: nothing is typed */
	unsigned char caps;
	unsigned char repeat;		/* the key that repeats, or 0 */
};

/* Characters one key types, at most 3, with the modifiers held now. */
static __inline int
hid_chars(const struct hid_tty *t, int layout, int code, unsigned char *out)
{
	const struct hid_state *s = &t->keys;
	int shift = hid_down(s, HID_LSHIFT) | hid_down(s, HID_RSHIFT);
	int ctrl = hid_down(s, HID_LCTRL) | hid_down(s, HID_RCTRL);
	int c = 0;

	if (code >= 0x04 && code <= 0x1d)
		shift ^= t->caps;
	switch (code) {
	case 0x28:	c = '\r'; break;
	case 0x29:	c = 033; break;
	case 0x2a:	c = 0177; break;	/* Backspace: the tty's erase character */
	case 0x2b:	c = '\t'; break;
	case 0x4c:	c = 0177; break;	/* Delete */
	case 0x4f:	case 0x50:	case 0x51:	case 0x52:
		out[0] = 033;			/* right, left, down, up */
		out[1] = '[';
		out[2] = "CDBA"[code - 0x4f];
		return (3);
	default:
		if ((c = hid_keypad(code)) != 0)
			break;
		if ((c = hid_printable(layout, code, shift)) == 0)
			return (0);
		if (ctrl) {
			if (c >= '@' && c <= '~')
				c &= 0x1f;
			else if (c == ' ')
				c = 0;
			else if (c == '?')
				c = 0177;
		}
	}
	out[0] = c;
	return (1);
}

/*
 * A record from the queue. out, of at least 18 bytes, gets what to type; *n its length. Returns 1 if a key has started to
 * repeat, so that the delay begins anew. Repeating has ended when t->repeat is 0.
 */
static __inline int
hid_tty_record(struct hid_tty *t, int layout, unsigned long head, unsigned long data, unsigned char *out, int *n)
{
	struct hid_change c[HID_MAXCHANGES];
	int i, k, len, started = 0;

	*n = 0;
	k = hid_record(&t->keys, head, data, c);
	if (t->open)
		return (0);
	for (i = 0; i < k; i++) {
		if (!c[i].press) {
			if (c[i].code == t->repeat)
				t->repeat = 0;
			continue;
		}
		if (hid_ismod(c[i].code))
			continue;
		t->repeat = 0;
		if (c[i].code == HID_CAPS) {
			t->caps ^= 1;
			continue;
		}
		if (*n > 15)
			break;
		len = hid_chars(t, layout, c[i].code, out + *n);
		*n += len;
		if (len != 0) {
			t->repeat = c[i].code;
			started = 1;
		}
	}
	return (started && t->repeat != 0);
}

/* The repeating key again; 0 if none. */
static __inline int
hid_tty_repeat(const struct hid_tty *t, int layout, unsigned char *out)
{

	return (t->repeat != 0 && !t->open ? hid_chars(t, layout, t->repeat, out) : 0);
}

/* Open and close by a program that reads the records. Keys held at either moment type nothing. */
static __inline void
hid_tty_open(struct hid_tty *t, int open)
{

	t->open = open;
	t->repeat = 0;
}

/* ---- X events ---- */

/* Keys of the device in the server's key map: the usages 0 to 8b, then the modifiers. */
#define HID_XPLAIN	0x8c
#define HID_XKEYS	(HID_XPLAIN + 8)

static __inline int
hid_xindex(int code)
{

	if (code < HID_XPLAIN)
		return (code);
	return (hid_ismod(code) ? HID_XPLAIN + code - 0xe0 : -1);
}

/* The keysym of the key at index i of the key map, 0 for none. */
static __inline unsigned long
hid_keysym(int layout, int i, int shift)
{
	static const struct {
		unsigned char code;
		unsigned short sym;
	} other[] = {
		{ 0x28, 0xff0d }, { 0x29, 0xff1b }, { 0x2a, 0xff08 }, { 0x2b, 0xff09 }, { HID_CAPS, 0xffe5 },
		{ 0x46, 0xff61 }, { 0x47, 0xff14 }, { 0x48, 0xff13 }, { 0x49, 0xff63 }, { 0x4a, 0xff50 },
		{ 0x4b, 0xff55 }, { 0x4c, 0xffff }, { 0x4d, 0xff57 }, { 0x4e, 0xff56 }, { 0x4f, 0xff53 },
		{ 0x50, 0xff51 }, { 0x51, 0xff54 }, { 0x52, 0xff52 }, { 0x53, 0xff7f }, { 0x54, 0xffaf },
		{ 0x55, 0xffaa }, { 0x56, 0xffad }, { 0x57, 0xffab }, { 0x58, 0xff8d }, { 0x59, 0xffb1 },
		{ 0x5a, 0xffb2 }, { 0x5b, 0xffb3 }, { 0x5c, 0xffb4 }, { 0x5d, 0xffb5 }, { 0x5e, 0xffb6 },
		{ 0x5f, 0xffb7 }, { 0x60, 0xffb8 }, { 0x61, 0xffb9 }, { 0x62, 0xffb0 }, { 0x63, 0xffae },
		{ 0x65, 0xff67 },
	};
	static const unsigned short mods[8] =	/* Control, Shift, Alt, Super; left, then right */
		{ 0xffe3, 0xffe1, 0xffe9, 0xffeb, 0xffe4, 0xffe2, 0xffea, 0xffec };
	int k, code = i < HID_XPLAIN ? i : 0xe0 + i - HID_XPLAIN;

	if (hid_ismod(code))
		return (shift ? 0 : mods[code - 0xe0]);
	if (code >= 0x3a && code <= 0x45)
		return (shift ? 0 : 0xffbe + code - 0x3a);	/* F1 to F12 */
	for (k = 0; k < (int)(sizeof(other) / sizeof(other[0])); k++)
		if (other[k].code == code)
			return (shift ? 0 : other[k].sym);
	if (layout == HID_JP)
		switch (code) {
		case 0x35:	return (shift ? 0 : 0xff2a);	/* Zenkaku_Hankaku */
		case 0x88:	return (shift ? 0 : 0xff27);	/* Hiragana_Katakana */
		case 0x8a:	return (shift ? 0 : 0xff23);	/* Henkan */
		case 0x8b:	return (shift ? 0 : 0xff22);	/* Muhenkan */
		}
	return (hid_printable(layout, code, shift));
}

/* Where events go. Buttons: bits 0 to 4 are X buttons 1 to 5. */
struct hid_sink {
	void (*key)(int index, int up);
	void (*mouse)(int buttons, int dx, int dy);
};

static __inline int
hid_xbuttons(const struct hid_state *s)
{
	int b = s->buttons[0] | s->buttons[1];

	return ((b & 1) | (b & 4) >> 1 | (b & 2) << 1);	/* left 1, middle 2, right 3 */
}

static __inline void
hid_x_record(struct hid_state *s, unsigned long head, unsigned long data, const struct hid_sink *sink)
{
	struct hid_change c[HID_MAXCHANGES];
	int i, n, x, wheel, buttons;

	n = hid_record(s, head, data, c);
	for (i = 0; i < n; i++)
		if ((x = hid_xindex(c[i].code)) >= 0)
			sink->key(x, !c[i].press);
	if ((head & 3) != 2)
		return;
	buttons = hid_xbuttons(s);
	sink->mouse(buttons, (short)(data >> 16), (short)data);
	wheel = (signed char)(head >> 24);
	/* Each notch is a press and release of button 4 (up) or 5; a long turn is cut off. */
	if (wheel > 16)
		wheel = 16;
	if (wheel < -16)
		wheel = -16;
	for (; wheel != 0; wheel += wheel > 0 ? -1 : 1) {
		sink->mouse(buttons | (wheel > 0 ? 8 : 16), 0, 0);
		sink->mouse(buttons, 0, 0);
	}
}

/* Release everything that is held, and forget it. */
static __inline void
hid_x_release(struct hid_state *s, const struct hid_sink *sink)
{
	int code, i, x;

	/* Keys first, then the modifiers. */
	for (i = 0; i < 512; i++) {
		code = i & 255;
		if (hid_ismod(code) == (i >= 256) && hid_down(s, code) && (x = hid_xindex(code)) >= 0)
			sink->key(x, 1);
	}
	if (hid_xbuttons(s) != 0)
		sink->mouse(0, 0, 0);
	for (i = 0; i < 32; i++)
		s->down[0][i] = s->down[1][i] = 0;
	s->buttons[0] = s->buttons[1] = 0;
}

#endif /* _HIDKBD_H_ */
