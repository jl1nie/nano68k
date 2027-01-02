/*
 * Serial port of the nano68k system: tty and console, 8N1.
 */
#include <sys/param.h>
#include <sys/systm.h>
#include <sys/kernel.h>
#include <sys/device.h>
#include <sys/conf.h>
#include <sys/ioctl.h>
#include <sys/proc.h>
#include <sys/tty.h>
#include <sys/fcntl.h>
#include <sys/syslog.h>
#include <sys/ucred.h>

#include <dev/cons.h>

#include <machine/cpu.h>
#include <machine/autoconf.h>
#include <machine/nanoreg.h>
#include <nano68k/nano68k/isr.h>

#include "nsio.h"
#include "fb.h"
#include "input.h"

#define NSIO_MAJOR	7
#define NSIO_SPEED	115200
#define NSIO_RING	1024		/* power of two */
#define NSIO_FRAMING	0x100		/* flag in the ring */

struct nsio_softc {
	struct device sc_dev;
	struct tty *sc_tty;
	u_int16_t sc_enable;		/* interrupt enable */
	/*
	 * At 115200 baud a byte comes every 87 us, faster than the tty code takes it. The
	 * interrupt only stores input, and nsiosoft() passes it on.
	 */
	u_int16_t sc_ring[NSIO_RING];
	u_int sc_in, sc_out;		/* free-running */
	int sc_lost;
	/* Sent text that the display still has to draw. */
	u_char sc_text[NSIO_RING];
	u_int sc_drawn, sc_sent;	/* free-running */
	int sc_wait;			/* output waits for the display */
};

cdev_decl(nsio);
static int	nsio_match(struct device *, struct cfdata *, void *);
static void	nsio_attach(struct device *, struct device *, void *);
static int	nsiointr(void *);
void		nsiosoft(void);
static void	nsiostart(struct tty *);
static int	nsioparam(struct tty *, struct termios *);
static int	nsiocngetc(dev_t);
static void	nsiocnputc(dev_t, int);
#if NFB > 0
static void	nsiodraw(struct nsio_softc *);
#endif

const struct cfattach nsio_ca = {
	sizeof(struct nsio_softc), nsio_match, nsio_attach
};
extern struct cfdriver nsio_cd;

static struct consdev nsiocons = {
	NULL, NULL, nsiocngetc, nsiocnputc, nullcnpollc, NULL,
	makedev(NSIO_MAJOR, 0), CN_REMOTE
};
struct consdev *cn_tab = &nsiocons;

#ifdef NANO138
#define REG(off)	REG4(SIO_BASE, off)
#else
#define REG(off)	REG2(SIO_BASE, off)
#endif

static int
nsio_match(struct device *parent, struct cfdata *cf, void *aux)
{
	struct mainbus_attach_args *ma = aux;

	return (cf->cf_unit == 0 && strcmp(ma->ma_name, "nsio") == 0);
}

static void
nsio_attach(struct device *parent, struct device *self, void *aux)
{
	struct nsio_softc *sc = (struct nsio_softc *)self;
	struct mainbus_attach_args *ma = aux;

	printf(": console\n");
	isrlink_autovec(nsiointr, sc, ma->ma_ilvl, ISRPRI_TTY);
	sc->sc_enable = SIO_RXINT;
	REG(SIO_ENABLE) = sc->sc_enable;
}

static int
nsiointr(void *arg)
{
	struct nsio_softc *sc = arg;
	struct tty *tp = sc->sc_tty;
	int st, c, claimed = 0;

	while ((st = REG(SIO_STATUS)) & SIO_RXRDY) {
		c = REG(SIO_DATA);
		claimed = 1;
		if (st & (SIO_OVERRUN | SIO_FRAMING)) {
			REG(SIO_STATUS) = st & (SIO_OVERRUN | SIO_FRAMING);
			if (st & SIO_FRAMING)
				c |= NSIO_FRAMING;
			if (st & SIO_OVERRUN)
				sc->sc_lost = 1;
		}
		if (sc->sc_in - sc->sc_out < NSIO_RING)
			sc->sc_ring[sc->sc_in++ % NSIO_RING] = c;
		else
			sc->sc_lost = 1;
		setsoftserial();
	}
	if ((sc->sc_enable & SIO_TXINT) && (st & SIO_TXROOM)) {
		claimed = 1;
		sc->sc_enable &= ~SIO_TXINT;
		REG(SIO_ENABLE) = sc->sc_enable;
		if (tp != NULL) {
			tp->t_state &= ~(TS_BUSY | TS_FLUSH);
			(*tp->t_linesw->l_start)(tp);
		}
	}
	return (claimed);
}

/*
 * Software interrupt: give stored input to the line discipline, then draw sent text.
 */
void
nsiosoft(void)
{
	struct nsio_softc *sc = nsio_cd.cd_devs[0];
	struct tty *tp = sc->sc_tty;
	int s, c;

	while (sc->sc_in != sc->sc_out) {
		c = sc->sc_ring[sc->sc_out % NSIO_RING];
		sc->sc_out++;
		if (tp == NULL || (tp->t_state & TS_ISOPEN) == 0)
			continue;
		s = spltty();
		(*tp->t_linesw->l_rint)((c & 0xff) |
		    (c & NSIO_FRAMING ? TTY_FE : 0), tp);
		splx(s);
	}
	if (sc->sc_lost) {
		sc->sc_lost = 0;
		log(LOG_WARNING, "%s: input lost\n", sc->sc_dev.dv_xname);
	}
#if NINPUT > 0
	input_soft();
#endif
#if NFB > 0
	nsiodraw(sc);
#endif
}

#if NINPUT > 0
/* Characters from the keyboard, as if the serial port had received them. */
void
nsiotype(const u_char *p, int n)
{
	struct nsio_softc *sc;
	struct tty *tp;
	int s;

	if (nsio_cd.cd_ndevs == 0 || (sc = nsio_cd.cd_devs[0]) == NULL ||
	    (tp = sc->sc_tty) == NULL || (tp->t_state & TS_ISOPEN) == 0)
		return;
	s = spltty();
	while (n-- > 0)
		(*tp->t_linesw->l_rint)(*p++, tp);
	splx(s);
}
#endif

#if NFB > 0
static int nsio_drawing;

/*
 * Draw some text. Drawing is too slow for the interrupt handler. One piece at a time, so that
 * input is looked at in between.
 */
static void
nsiodraw(struct nsio_softc *sc)
{
	u_int at = sc->sc_drawn % NSIO_RING, n = sc->sc_sent - sc->sc_drawn;
	int s;

	if (n == 0 || nsio_drawing)
		return;
	n = min(min(n, NSIO_RING - at), 64);
	nsio_drawing = 1;
	fb_output(&sc->sc_text[at], n);
	nsio_drawing = 0;
	s = spltty();
	sc->sc_drawn += n;
	if (sc->sc_drawn != sc->sc_sent)
		setsoftserial();
	if (sc->sc_wait && sc->sc_sent - sc->sc_drawn <= NSIO_RING / 2) {
		sc->sc_wait = 0;
		if (sc->sc_tty != NULL)
			nsiostart(sc->sc_tty);
	}
	splx(s);
}
#endif

static void
nsiostart(struct tty *tp)
{
	struct nsio_softc *sc = nsio_cd.cd_devs[minor(tp->t_dev)];
	int s;
#if NFB > 0
	int c, n;
#endif

	s = spltty();
	if (tp->t_state & (TS_BUSY | TS_TIMEOUT | TS_TTSTOP))
		goto out;
	if (tp->t_outq.c_cc <= tp->t_lowat) {
		if (tp->t_state & TS_ASLEEP) {
			tp->t_state &= ~TS_ASLEEP;
			wakeup(&tp->t_outq);
		}
		selwakeup(&tp->t_wsel);
	}
	if (tp->t_outq.c_cc == 0)
		goto out;
#if NFB > 0
	/* A full buffer stops output until some of it is drawn. */
	if (sc->sc_sent - sc->sc_drawn > NSIO_RING - 64) {
		sc->sc_wait = 1;
		goto out;
	}
	for (n = 0; n < 32 && tp->t_outq.c_cc != 0 &&
	    (REG(SIO_STATUS) & SIO_TXROOM); n++) {
		c = getc(&tp->t_outq);
		REG(SIO_DATA) = c;
		sc->sc_text[sc->sc_sent++ % NSIO_RING] = c;
	}
	setsoftserial();
#else
	while (tp->t_outq.c_cc != 0 && (REG(SIO_STATUS) & SIO_TXROOM))
		REG(SIO_DATA) = getc(&tp->t_outq);
#endif
	tp->t_state |= TS_BUSY;
	sc->sc_enable |= SIO_TXINT;
	REG(SIO_ENABLE) = sc->sc_enable;
out:
	splx(s);
}

void
nsiostop(struct tty *tp, int flag)
{
	int s;

	s = spltty();
	if ((tp->t_state & (TS_BUSY | TS_TTSTOP)) == TS_BUSY)
		tp->t_state |= TS_FLUSH;
	splx(s);
}

static int
nsioparam(struct tty *tp, struct termios *t)
{
	u_int32_t div;
	int s;

	if (t->c_ispeed && t->c_ispeed != t->c_ospeed)
		return (EINVAL);
	if (t->c_ospeed != 0) {
		div = (cpu_hz + t->c_ospeed / 2) / t->c_ospeed;
		if (div < 16 || div > 0xffff)
			return (EINVAL);
		if (tp->t_ospeed != t->c_ospeed) {
			s = spltty();
			REG(SIO_DIVISOR) = div;
			splx(s);
		}
	}
	/* The hardware knows one format and no modem lines. */
	t->c_cflag &= ~(CSIZE | CSTOPB | PARENB | PARODD | HUPCL);
	t->c_cflag |= CS8 | CLOCAL;
	tp->t_ispeed = t->c_ispeed;
	tp->t_ospeed = t->c_ospeed;
	tp->t_cflag = t->c_cflag;
	return (0);
}

int
nsioopen(dev_t dev, int flag, int mode, struct proc *p)
{
	struct nsio_softc *sc;
	struct tty *tp;
	struct termios t;
	int error;

	if (minor(dev) >= nsio_cd.cd_ndevs ||
	    (sc = nsio_cd.cd_devs[minor(dev)]) == NULL)
		return (ENXIO);
	if ((tp = sc->sc_tty) == NULL) {
		tp = ttymalloc();
		tty_attach(tp);
		sc->sc_tty = tp;
	} else if ((tp->t_state & TS_ISOPEN) && (tp->t_state & TS_XCLUDE) &&
	    p->p_ucred->cr_uid != 0)
		return (EBUSY);

	tp->t_oproc = nsiostart;
	tp->t_param = nsioparam;
	tp->t_hwiflow = NULL;
	tp->t_dev = dev;
	if ((tp->t_state & TS_ISOPEN) == 0 && tp->t_wopen == 0) {
		t.c_ispeed = t.c_ospeed = NSIO_SPEED;
		t.c_cflag = TTYDEF_CFLAG;
		tp->t_ospeed = 0;	/* force the divisor */
		if ((error = nsioparam(tp, &t)) != 0)
			return (error);
		tp->t_iflag = TTYDEF_IFLAG;
		tp->t_oflag = TTYDEF_OFLAG;
		tp->t_lflag = TTYDEF_LFLAG;
		ttychars(tp);
		ttsetwater(tp);
		tp->t_state |= TS_CARR_ON;
	}
	if ((error = ttyopen(tp, 0, flag & O_NONBLOCK)) != 0)
		return (error);
	return ((*tp->t_linesw->l_open)(dev, tp));
}

int
nsioclose(dev_t dev, int flag, int mode, struct proc *p)
{
	struct tty *tp = nsiotty(dev);

	(*tp->t_linesw->l_close)(tp, flag);
	return (ttyclose(tp));
}

int
nsioread(dev_t dev, struct uio *uio, int flag)
{
	struct tty *tp = nsiotty(dev);

	return ((*tp->t_linesw->l_read)(tp, uio, flag));
}

int
nsiowrite(dev_t dev, struct uio *uio, int flag)
{
	struct tty *tp = nsiotty(dev);

	return ((*tp->t_linesw->l_write)(tp, uio, flag));
}

int
nsiopoll(dev_t dev, int events, struct proc *p)
{
	struct tty *tp = nsiotty(dev);

	return ((*tp->t_linesw->l_poll)(tp, events, p));
}

int
nsioioctl(dev_t dev, u_long cmd, caddr_t data, int flag, struct proc *p)
{
	struct tty *tp = nsiotty(dev);
	int error;

	error = (*tp->t_linesw->l_ioctl)(tp, cmd, data, flag, p);
	if (error == EPASSTHROUGH)
		error = ttioctl(tp, cmd, data, flag, p);
	return (error);
}

struct tty *
nsiotty(dev_t dev)
{

	return (((struct nsio_softc *)nsio_cd.cd_devs[minor(dev)])->sc_tty);
}

/*
 * Console. The boot ROM has sent text at the reset speed already.
 */
static int
nsiocngetc(dev_t dev)
{
	int s, c;

	s = splhigh();
	while ((REG(SIO_STATUS) & SIO_RXRDY) == 0)
		;
	c = REG(SIO_DATA);
	splx(s);
	return (c);
}

static void
nsiocnputc(dev_t dev, int c)
{
#if NFB > 0
	struct nsio_softc *sc;
	u_char text = c;
#endif
	int s;

	s = splhigh();
	while ((REG(SIO_STATUS) & SIO_TXROOM) == 0)
		;
	REG(SIO_DATA) = c;
#if NFB > 0
	/*
	 * No software interrupts come while booting or after a panic, so draw at once. Otherwise
	 * keep the order with text of the tty. A full buffer loses text on the display only.
	 */
	if ((cold || panicstr != NULL) && !nsio_drawing) {
		nsio_drawing = 1;
		fb_output(&text, 1);
		nsio_drawing = 0;
	} else if (nsio_cd.cd_ndevs > 0 && (sc = nsio_cd.cd_devs[0]) != NULL &&
	    sc->sc_sent - sc->sc_drawn < NSIO_RING) {
		sc->sc_text[sc->sc_sent++ % NSIO_RING] = c;
		setsoftserial();
	}
#endif
	splx(s);
}
