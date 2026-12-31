/*
 * Serial port of nano68k on the Tang Console 138K: tty and console, 8N1.
 *
 * There is one port and it is the console. It keeps the speed the boot ROM has set, whatever
 * stty or getty ask for: the ROM's and the kernel's own messages use it too.
 */
#include <sys/cdefs.h>
__KERNEL_RCSID(0, "$nano68k$");

#include <sys/param.h>
#include <sys/systm.h>
#include <sys/bus.h>
#include <sys/conf.h>
#include <sys/device.h>
#include <sys/fcntl.h>
#include <sys/intr.h>
#include <sys/kauth.h>
#include <sys/lwp.h>
#include <sys/syslog.h>
#include <sys/tty.h>

#include <dev/cons.h>

#include <virt68k/dev/mainbusvar.h>
#include <virt68k/dev/n138reg.h>

#include "ioconf.h"

#define	NSER_SPEED	115200
#define	NSER_RING	1024		/* power of two */
#define	NSER_FE		0x100		/* framing error, in the ring */

struct nser_softc {
	device_t sc_dev;
	bus_space_tag_t sc_bst;
	bus_space_handle_t sc_bsh;
	struct tty *sc_tty;
	void *sc_si;
	/*
	 * Everything below is protected by the lock of the tty. The interrupt handler only stores
	 * input here; nser_soft() gives it to the line discipline.
	 */
	uint32_t sc_enable;
	u_int sc_in, sc_out;		/* free-running */
	bool sc_lost;
	uint16_t sc_ring[NSER_RING];
};

static int	nser_match(device_t, cfdata_t, void *);
static void	nser_attach(device_t, device_t, void *);
static int	nser_intr(void *);
static void	nser_soft(void *);
static void	nser_start(struct tty *);
static int	nser_param(struct tty *, struct termios *);

static int	nser_cngetc(dev_t);
static void	nser_cnputc(dev_t, int);
static void	nser_cnpollc(dev_t, int);

CFATTACH_DECL_NEW(nser, sizeof(struct nser_softc),
    nser_match, nser_attach, NULL, NULL);

static dev_type_open(nser_open);
static dev_type_close(nser_close);
static dev_type_read(nser_read);
static dev_type_write(nser_write);
static dev_type_ioctl(nser_ioctl);
static dev_type_stop(nser_stop);
static dev_type_tty(nser_tty);
static dev_type_poll(nser_poll);

const struct cdevsw nser_cdevsw = {
	.d_open = nser_open,
	.d_close = nser_close,
	.d_read = nser_read,
	.d_write = nser_write,
	.d_ioctl = nser_ioctl,
	.d_stop = nser_stop,
	.d_tty = nser_tty,
	.d_poll = nser_poll,
	.d_mmap = nommap,
	.d_kqfilter = ttykqfilter,
	.d_discard = nodiscard,
	.d_flag = D_TTY,
};

static struct consdev nser_consdev = {
	.cn_getc = nser_cngetc,
	.cn_putc = nser_cnputc,
	.cn_pollc = nser_cnpollc,
	.cn_dev = NODEV,
	.cn_pri = CN_REMOTE,
};
static bus_space_tag_t nser_cnbst;
static bus_space_handle_t nser_cnbsh;

#define	RD(sc, r)	bus_space_read_4((sc)->sc_bst, (sc)->sc_bsh, (r))
#define	WR(sc, r, v)	bus_space_write_4((sc)->sc_bst, (sc)->sc_bsh, (r), (v))

static const struct device_compatible_entry compat_data[] = {
	{ .compat = "nano68k,serial" },
	DEVICE_COMPAT_EOL
};

static int
nser_match(device_t parent, cfdata_t cf, void *aux)
{

	return mainbus_compatible_match(aux, compat_data);
}

static void
nser_attach(device_t parent, device_t self, void *aux)
{
	struct nser_softc *sc = device_private(self);
	struct mainbus_attach_args *ma = aux;
	char buf[INTR_STRING_BUFSIZE];
	struct tty *tp;
	void *ih;

	sc->sc_dev = self;
	sc->sc_bst = ma->ma_st;
	aprint_naive("\n");
	aprint_normal(": nano68k serial port\n");
	if (bus_space_map(ma->ma_st, ma->ma_addr, ma->ma_size, 0,
	    &sc->sc_bsh) != 0) {
		aprint_error_dev(self, "couldn't map registers\n");
		return;
	}

	sc->sc_si = softint_establish(SOFTINT_SERIAL, nser_soft, sc);
	if (sc->sc_si == NULL) {
		aprint_error_dev(self, "couldn't get a soft interrupt\n");
		return;
	}
	tp = tty_alloc();
	tp->t_oproc = nser_start;
	tp->t_param = nser_param;
	tp->t_softc = sc;
	tp->t_dev = makedev(cdevsw_lookup_major(&nser_cdevsw),
	    device_unit(self));
	mutex_spin_enter(&tty_lock);
	sc->sc_tty = tp;
	mutex_spin_exit(&tty_lock);
	tty_attach(tp);

	WR(sc, NSER_ENABLE, 0);
	ih = intr_establish(nser_intr, sc, ma->ma_irq, IPL_TTY, 0);
	if (ih == NULL) {
		aprint_error_dev(self, "couldn't establish interrupt\n");
		return;
	}
	aprint_normal_dev(self, "interrupting at %s\n",
	    intr_string(ih, buf, sizeof(buf)));
	if (cn_tab == &nser_consdev) {
		cn_tab->cn_dev = tp->t_dev;
		aprint_normal_dev(self, "console\n");
	}
}

static int
nser_intr(void *arg)
{
	struct nser_softc *sc = arg;
	struct tty *tp = sc->sc_tty;
	uint32_t st, c;
	int claimed = 0;

	ttylock(tp);
	while ((st = RD(sc, NSER_STATUS)) & NSER_RXRDY) {
		claimed = 1;
		c = RD(sc, NSER_DATA) & 0xff;
		if (st & (NSER_OVERRUN | NSER_FRAMING)) {
			WR(sc, NSER_STATUS, st & (NSER_OVERRUN | NSER_FRAMING));
			if (st & NSER_FRAMING)
				c |= NSER_FE;
			if (st & NSER_OVERRUN)
				sc->sc_lost = true;
		}
		if (sc->sc_in - sc->sc_out < NSER_RING)
			sc->sc_ring[sc->sc_in++ % NSER_RING] = c;
		else
			sc->sc_lost = true;
	}
	if (claimed)
		softint_schedule(sc->sc_si);
	/* The transmitter asks only while enabled; st may be older than that, which is harmless. */
	if ((sc->sc_enable & NSER_TXINT) != 0 && (st & NSER_TXROOM) != 0) {
		claimed = 1;
		sc->sc_enable &= ~NSER_TXINT;
		WR(sc, NSER_ENABLE, sc->sc_enable);
		CLR(tp->t_state, TS_BUSY | TS_FLUSH);
		(*tp->t_linesw->l_start)(tp);
	}
	ttyunlock(tp);
	return claimed;
}

static void
nser_soft(void *arg)
{
	struct nser_softc *sc = arg;
	struct tty *tp = sc->sc_tty;
	bool lost;
	int c;

	ttylock(tp);
	while (sc->sc_in != sc->sc_out) {
		c = sc->sc_ring[sc->sc_out++ % NSER_RING];
		if (!ISSET(tp->t_state, TS_ISOPEN))
			continue;
		ttyunlock(tp);
		(*tp->t_linesw->l_rint)((c & 0xff) |
		    (c & NSER_FE ? TTY_FE : 0), tp);
		ttylock(tp);
	}
	lost = sc->sc_lost;
	sc->sc_lost = false;
	ttyunlock(tp);
	if (lost)
		log(LOG_WARNING, "%s: input lost\n", device_xname(sc->sc_dev));
}

/*
 * Fill the FIFO. TS_BUSY then lasts until the FIFO is half empty.
 */
static void
nser_start(struct tty *tp)
{
	struct nser_softc *sc = tp->t_softc;
	int c;

	KASSERT(ttylocked(tp));

	if (ISSET(tp->t_state, TS_BUSY | TS_TIMEOUT | TS_TTSTOP) ||
	    !ttypull(tp))
		return;
	while ((RD(sc, NSER_STATUS) & NSER_TXROOM) != 0 &&
	    (c = getc(&tp->t_outq)) != -1)
		WR(sc, NSER_DATA, c);
	SET(tp->t_state, TS_BUSY);
	sc->sc_enable |= NSER_TXINT;
	WR(sc, NSER_ENABLE, sc->sc_enable);
}

static void
nser_stop(struct tty *tp, int flag)
{

	KASSERT(ttylocked(tp));
	if (ISSET(tp->t_state, TS_BUSY) && !ISSET(tp->t_state, TS_TTSTOP))
		SET(tp->t_state, TS_FLUSH);
}

static int
nser_param(struct tty *tp, struct termios *t)
{

	if (t->c_ispeed != 0 && t->c_ispeed != t->c_ospeed)
		return EINVAL;
	/* One format, one speed, no modem lines. */
	t->c_ispeed = t->c_ospeed = NSER_SPEED;
	CLR(t->c_cflag, CSIZE | CSTOPB | PARENB | PARODD | HUPCL | CRTSCTS);
	SET(t->c_cflag, CS8 | CLOCAL);
	tp->t_ispeed = t->c_ispeed;
	tp->t_ospeed = t->c_ospeed;
	tp->t_cflag = t->c_cflag;
	return 0;
}

static int
nser_open(dev_t dev, int flag, int mode, struct lwp *l)
{
	struct nser_softc *sc = device_lookup_private(&nser_cd, minor(dev));
	struct termios t;
	struct tty *tp;
	int error;

	if (sc == NULL)
		return ENXIO;
	mutex_spin_enter(&tty_lock);
	tp = sc->sc_tty;
	mutex_spin_exit(&tty_lock);
	if (tp == NULL)
		return ENXIO;
	if (kauth_authorize_device_tty(l->l_cred, KAUTH_DEVICE_TTY_OPEN, tp))
		return EBUSY;

	ttylock(tp);
	if (ISSET(tp->t_state, TS_KERN_ONLY)) {
		ttyunlock(tp);
		return EBUSY;
	}
	if (!ISSET(tp->t_state, TS_ISOPEN) && tp->t_wopen == 0) {
		tp->t_dev = dev;
		ttychars(tp);
		tp->t_iflag = TTYDEF_IFLAG;
		tp->t_oflag = TTYDEF_OFLAG;
		tp->t_lflag = TTYDEF_LFLAG;
		t.c_cflag = TTYDEF_CFLAG;
		t.c_ispeed = t.c_ospeed = NSER_SPEED;
		(void)nser_param(tp, &t);
		ttsetwater(tp);
		sc->sc_enable |= NSER_RXINT;
		WR(sc, NSER_ENABLE, sc->sc_enable);
	}
	SET(tp->t_state, TS_CARR_ON);
	ttyunlock(tp);

	error = ttyopen(tp, 0, ISSET(flag, O_NONBLOCK));
	if (error == 0) {
		error = (*tp->t_linesw->l_open)(dev, tp);
		if (error != 0)
			ttyclose(tp);
	}
	return error;
}

/*
 * Reception stays on after the first open: characters nobody reads are thrown away.
 */
static int
nser_close(dev_t dev, int flag, int mode, struct lwp *l)
{
	struct tty *tp = nser_tty(dev);

	if (!ISSET(tp->t_state, TS_ISOPEN) || ISSET(tp->t_state, TS_KERN_ONLY))
		return 0;
	(*tp->t_linesw->l_close)(tp, flag);
	ttyclose(tp);
	return 0;
}

static int
nser_read(dev_t dev, struct uio *uio, int flag)
{
	struct tty *tp = nser_tty(dev);

	return (*tp->t_linesw->l_read)(tp, uio, flag);
}

static int
nser_write(dev_t dev, struct uio *uio, int flag)
{
	struct tty *tp = nser_tty(dev);

	return (*tp->t_linesw->l_write)(tp, uio, flag);
}

static int
nser_poll(dev_t dev, int events, struct lwp *l)
{
	struct tty *tp = nser_tty(dev);

	return (*tp->t_linesw->l_poll)(tp, events, l);
}

static int
nser_ioctl(dev_t dev, u_long cmd, void *data, int flag, struct lwp *l)
{
	struct tty *tp = nser_tty(dev);
	int error;

	error = (*tp->t_linesw->l_ioctl)(tp, cmd, data, flag, l);
	if (error == EPASSTHROUGH)
		error = ttioctl(tp, cmd, data, flag, l);
	return error;
}

static struct tty *
nser_tty(dev_t dev)
{
	struct nser_softc *sc = device_lookup_private(&nser_cd, minor(dev));

	return sc->sc_tty;
}

/*
 * Console
 */
void
nser_cnattach(bus_space_tag_t bst, bus_space_handle_t bsh)
{

	nser_cnbst = bst;
	nser_cnbsh = bsh;
	cn_tab = &nser_consdev;
}

static int
nser_cngetc(dev_t dev)
{
	int s, c = -1;

	s = splhigh();
	if (bus_space_read_4(nser_cnbst, nser_cnbsh, NSER_STATUS) & NSER_RXRDY)
		c = bus_space_read_4(nser_cnbst, nser_cnbsh, NSER_DATA) & 0xff;
	splx(s);
	return c;
}

static void
nser_cnputc(dev_t dev, int c)
{
	int s;

	s = splhigh();
	while ((bus_space_read_4(nser_cnbst, nser_cnbsh, NSER_STATUS) &
	    NSER_TXROOM) == 0)
		continue;
	bus_space_write_4(nser_cnbst, nser_cnbsh, NSER_DATA, c & 0xff);
	splx(s);
}

static void
nser_cnpollc(dev_t dev, int on)
{
}
