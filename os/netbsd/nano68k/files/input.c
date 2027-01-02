/*
 * Keyboard and mouse of the nano68k system: /dev/input0 gives the records of the circuit, and while nobody has it open the
 * keys type on the console. Behavior: docs/system/input138.md; key tables: hidkbd.h
 */
#include <sys/param.h>
#include <sys/systm.h>
#include <sys/kernel.h>
#include <sys/callout.h>
#include <sys/device.h>
#include <sys/conf.h>
#include <sys/errno.h>
#include <sys/ioctl.h>
#include <sys/filio.h>
#include <sys/ttycom.h>
#include <sys/poll.h>
#include <sys/proc.h>
#include <sys/user.h>
#include <sys/select.h>
#include <sys/signalvar.h>
#include <sys/vnode.h>

#include <machine/cpu.h>
#include <machine/autoconf.h>
#include <machine/nanoreg.h>
#include <machine/hidkbd.h>
#include <nano68k/nano68k/isr.h>

#define RING	32			/* records, a power of two */

#define REG(off)	REG4(INPUT_BASE, off)

struct input_softc {
	struct device sc_dev;
	/*
	 * Records taken from the circuit. When it is full the rest stay in the circuit's queue, which keeps the newest
	 * state, and its interrupt is masked.
	 */
	u_int32_t sc_ring[RING][2];
	u_int sc_in, sc_out;		/* free-running */
	int sc_masked;
	struct hid_tty sc_tty;		/* what is held; typing on the console */
	struct callout sc_repeat;
	int sc_odd;			/* to average 20 repeats a second */
	struct selinfo sc_sel;
	int sc_async, sc_pgid;
};

cdev_decl(input);
static int	input_match(struct device *, struct cfdata *, void *);
static void	input_attach(struct device *, struct device *, void *);
static int	inputintr(void *);
static void	input_repeat(void *);

const struct cfattach input_ca = {
	sizeof(struct input_softc), input_match, input_attach
};
extern struct cfdriver input_cd;

/*
 * Read a register that may not be there: an older circuit answers with a bus error. badaddr() does not see it here, as the
 * page is untranslated; a fault with pcb_onfault set does.
 */
static int
input_probe(paddr_t addr, u_int32_t *value)
{
	u_int32_t x;
	int ok;

	__asm __volatile(
	    "movl #1f,%2@\n\t"
	    "movl %3@,%1\n\t"
	    "nop\n\t"
	    "moveq #1,%0\n\t"
	    "jra 2f\n"
	    "1:\tmoveq #0,%0\n"
	    "2:\tclrl %2@"
	    : "=&d" (ok), "=&d" (x)
	    : "a" (&curproc->p_addr->u_pcb.pcb_onfault), "a" (addr)
	    : "cc", "memory");
	if (ok)
		*value = x;
	return (ok);
}

static int
input_match(struct device *parent, struct cfdata *cf, void *aux)
{
	struct mainbus_attach_args *ma = aux;
	u_int32_t id;

	return (cf->cf_unit == 0 && strcmp(ma->ma_name, "input") == 0 &&
	    input_probe(ma->ma_addr + INPUT_ID, &id) && id == INPUT_IDVALUE);
}

/* Take records while there is room. Interrupts of the circuit are blocked. */
static void
input_pull(struct input_softc *sc)
{
	u_int32_t *r;

	while (sc->sc_in - sc->sc_out < RING && (REG(INPUT_STATUS) & INPUT_WAITING)) {
		r = sc->sc_ring[sc->sc_in % RING];
		r[0] = REG(INPUT_HEAD);
		r[1] = REG(INPUT_DATA);
		REG(INPUT_POP) = 1;
		sc->sc_in++;
	}
}

static void
input_unmask(struct input_softc *sc)
{

	if (sc->sc_masked && sc->sc_in - sc->sc_out < RING) {
		sc->sc_masked = 0;
		REG(INPUT_INTEN) = 1;
	}
}

/*
 * The oldest record of the ring. Returns as hid_tty_record(). One copy of that: it is inline code.
 */
static int
input_next(struct input_softc *sc, u_char *text, int *n)
{
	u_int32_t *r = sc->sc_ring[sc->sc_out++ % RING];

	return (hid_tty_record(&sc->sc_tty, keyboard_layout, r[0], r[1], text, n));
}

/* Forget all waiting records, but follow what they say is held. Only while open: nothing is typed. */
static void
input_flush(struct input_softc *sc)
{
	u_char text[18];
	int i, n;

	for (i = 0; i < 3 * RING; i++) {
		if (sc->sc_in == sc->sc_out)
			input_pull(sc);
		if (sc->sc_in == sc->sc_out)
			break;
		(void)input_next(sc, text, &n);
	}
	input_unmask(sc);
}

static void
input_attach(struct device *parent, struct device *self, void *aux)
{
	struct input_softc *sc = (struct input_softc *)self;
	struct mainbus_attach_args *ma = aux;
	int s;

	printf(": keyboard and mouse\n");
	callout_init(&sc->sc_repeat);
	s = spltty();
	REG(INPUT_INTEN) = 0;
	/* What was typed while booting is dropped. */
	hid_tty_open(&sc->sc_tty, 1);
	input_flush(sc);
	hid_tty_open(&sc->sc_tty, 0);
	REG(INPUT_STATUS) = INPUT_LOST;
	isrlink_autovec(inputintr, sc, ma->ma_ilvl, ISRPRI_TTY);
	REG(INPUT_INTEN) = 1;
	splx(s);
}

static int
inputintr(void *arg)
{
	struct input_softc *sc = arg;

	if (sc->sc_masked || (REG(INPUT_STATUS) & INPUT_WAITING) == 0)
		return (0);
	input_pull(sc);
	if (REG(INPUT_STATUS) & INPUT_WAITING) {
		sc->sc_masked = 1;
		REG(INPUT_INTEN) = 0;
	}
	setsoftserial();		/* nsiosoft() calls input_soft() */
	return (1);
}

/*
 * Software interrupt: wake the reader, or type. Nothing of this runs at the interrupt's level, and spltty() raises from
 * here.
 */
void
input_soft(void)
{
	struct input_softc *sc;
	u_char text[18];
	int s, n;

	if (input_cd.cd_ndevs == 0 || (sc = input_cd.cd_devs[0]) == NULL)
		return;
	for (;;) {
		s = spltty();
		if (sc->sc_in == sc->sc_out) {
			splx(s);
			return;
		}
		if (sc->sc_tty.open) {
			wakeup(sc);
			selwakeup(&sc->sc_sel);
			if (sc->sc_async && sc->sc_pgid != 0)
				gsignal(sc->sc_pgid, SIGIO);
			splx(s);
			return;
		}
		if (input_next(sc, text, &n))
			callout_reset(&sc->sc_repeat, hz / 2, input_repeat, sc);
		else if (sc->sc_tty.repeat == 0)
			callout_stop(&sc->sc_repeat);
		input_unmask(sc);
		splx(s);
		if (n != 0)
			nsiotype(text, n);
	}
}

static void
input_repeat(void *arg)
{
	struct input_softc *sc = arg;
	u_char text[3];
	int s, n;

	s = spltty();
	n = hid_tty_repeat(&sc->sc_tty, keyboard_layout, text);
	if (n != 0) {
		sc->sc_odd ^= 1;
		callout_reset(&sc->sc_repeat, sc->sc_odd ? hz / 20 : (hz + 19) / 20, input_repeat, sc);
	}
	splx(s);
	if (n != 0)
		nsiotype(text, n);
}

int
inputopen(dev_t dev, int flag, int mode, struct proc *p)
{
	struct input_softc *sc;
	int s;

	if (minor(dev) >= input_cd.cd_ndevs || (sc = input_cd.cd_devs[minor(dev)]) == NULL)
		return (ENXIO);
	if (sc->sc_tty.open)
		return (EBUSY);
	s = spltty();
	hid_tty_open(&sc->sc_tty, 1);
	callout_stop(&sc->sc_repeat);
	sc->sc_async = sc->sc_pgid = 0;
	input_flush(sc);
	splx(s);
	return (0);
}

/* The last close, also when the process dies: the keys type again. */
int
inputclose(dev_t dev, int flag, int mode, struct proc *p)
{
	struct input_softc *sc = input_cd.cd_devs[minor(dev)];
	int s;

	s = spltty();
	input_flush(sc);
	hid_tty_open(&sc->sc_tty, 0);
	sc->sc_async = 0;
	splx(s);
	return (0);
}

/* Whole records of 8 bytes, HEAD then DATA. */
int
inputread(dev_t dev, struct uio *uio, int flag)
{
	struct input_softc *sc = input_cd.cd_devs[minor(dev)];
	u_int32_t record[2];
	int s, error = 0;

	if (uio->uio_resid < sizeof(record))
		return (EINVAL);
	s = spltty();
	while (sc->sc_in == sc->sc_out && error == 0)
		error = (flag & IO_NDELAY) ? EWOULDBLOCK : tsleep(sc, PZERO | PCATCH, "input", 0);
	while (error == 0 && sc->sc_in != sc->sc_out && uio->uio_resid >= sizeof(record)) {
		record[0] = sc->sc_ring[sc->sc_out % RING][0];
		record[1] = sc->sc_ring[sc->sc_out % RING][1];
		sc->sc_out++;
		input_unmask(sc);
		splx(s);
		error = uiomove((caddr_t)record, sizeof(record), uio);
		s = spltty();
	}
	splx(s);
	return (error);
}

int
inputpoll(dev_t dev, int events, struct proc *p)
{
	struct input_softc *sc = input_cd.cd_devs[minor(dev)];
	int s, revents = 0;

	s = spltty();
	if (events & (POLLIN | POLLRDNORM)) {
		if (sc->sc_in != sc->sc_out)
			revents = events & (POLLIN | POLLRDNORM);
		else
			selrecord(p, &sc->sc_sel);
	}
	splx(s);
	return (revents);
}

int
inputioctl(dev_t dev, u_long cmd, caddr_t data, int flag, struct proc *p)
{
	struct input_softc *sc = input_cd.cd_devs[minor(dev)];

	switch (cmd) {
	case FIONBIO:		/* read() gets it in its flag */
		break;
	case FIOASYNC:
		sc->sc_async = *(int *)data != 0;
		break;
	case TIOCSPGRP:		/* also F_SETOWN: SIGIO goes to this process group */
		sc->sc_pgid = *(int *)data;
		break;
	case TIOCGPGRP:
		*(int *)data = sc->sc_pgid;
		break;
	default:
		return (ENOTTY);
	}
	return (0);
}
