/*
 * SD host controller of nano68k on the Tang Console 138K, for sdmmc(4).
 *
 * The controller moves whole blocks between the card and up to 32 segments of RAM. Segments must
 * start and end on a cache line; other requests go through a buffer of our own.
 */
#include <sys/cdefs.h>
__KERNEL_RCSID(0, "$nano68k$");

#include <sys/param.h>
#include <sys/systm.h>
#include <sys/bus.h>
#include <sys/condvar.h>
#include <sys/device.h>
#include <sys/intr.h>
#include <sys/kernel.h>
#include <sys/mutex.h>

#include <dev/sdmmc/sdmmcchip.h>
#include <dev/sdmmc/sdmmcreg.h>
#include <dev/sdmmc/sdmmcvar.h>

#include <machine/bootinfo.h>

#include <virt68k/dev/mainbusvar.h>
#include <virt68k/dev/n138reg.h>

struct nsdh_softc {
	device_t sc_dev;
	bus_space_tag_t sc_bst;
	bus_space_handle_t sc_bsh;
	bus_dma_tag_t sc_dmat;
	u_int sc_khz;			/* CPU clock */

	kmutex_t sc_lock;
	kcondvar_t sc_cv;
	uint32_t sc_ctrl;		/* without NSDH_INTEN */
	uint32_t sc_status;		/* from the interrupt handler */

	bus_dmamap_t sc_bmap;		/* for requests that are not aligned */
	void *sc_bbuf;
};

static int	nsdh_match(device_t, cfdata_t, void *);
static void	nsdh_attach(device_t, device_t, void *);
static int	nsdh_intr(void *);

static int	nsdh_host_reset(sdmmc_chipset_handle_t);
static uint32_t	nsdh_host_ocr(sdmmc_chipset_handle_t);
static int	nsdh_host_maxblklen(sdmmc_chipset_handle_t);
static int	nsdh_card_detect(sdmmc_chipset_handle_t);
static int	nsdh_write_protect(sdmmc_chipset_handle_t);
static int	nsdh_bus_power(sdmmc_chipset_handle_t, uint32_t);
static int	nsdh_bus_clock(sdmmc_chipset_handle_t, int);
static int	nsdh_bus_width(sdmmc_chipset_handle_t, int);
static int	nsdh_bus_rod(sdmmc_chipset_handle_t, int);
static void	nsdh_exec_command(sdmmc_chipset_handle_t,
		    struct sdmmc_command *);
static void	nsdh_card_enable_intr(sdmmc_chipset_handle_t, int);
static void	nsdh_card_intr_ack(sdmmc_chipset_handle_t);

static struct sdmmc_chip_functions nsdh_functions = {
	.host_reset = nsdh_host_reset,
	.host_ocr = nsdh_host_ocr,
	.host_maxblklen = nsdh_host_maxblklen,
	.card_detect = nsdh_card_detect,
	.write_protect = nsdh_write_protect,
	.bus_power = nsdh_bus_power,
	.bus_clock = nsdh_bus_clock,
	.bus_width = nsdh_bus_width,
	.bus_rod = nsdh_bus_rod,
	.exec_command = nsdh_exec_command,
	.card_enable_intr = nsdh_card_enable_intr,
	.card_intr_ack = nsdh_card_intr_ack,
};

CFATTACH_DECL_NEW(nsdh, sizeof(struct nsdh_softc),
    nsdh_match, nsdh_attach, NULL, NULL);

#define	RD(sc, r)	bus_space_read_4((sc)->sc_bst, (sc)->sc_bsh, (r))
#define	WR(sc, r, v)	bus_space_write_4((sc)->sc_bst, (sc)->sc_bsh, (r), (v))

static const struct device_compatible_entry compat_data[] = {
	{ .compat = "nano68k,sdhost" },
	DEVICE_COMPAT_EOL
};

static int
nsdh_match(device_t parent, cfdata_t cf, void *aux)
{

	return mainbus_compatible_match(aux, compat_data);
}

static int
nsdh_alloc_buffer(struct nsdh_softc *sc)
{
	bus_dma_segment_t segs[SDMMC_MAXNSEGS];
	int error, n;

	error = bus_dmamem_alloc(sc->sc_dmat, MAXPHYS, PAGE_SIZE, 0, segs,
	    __arraycount(segs), &n, BUS_DMA_WAITOK);
	if (error)
		return error;
	error = bus_dmamem_map(sc->sc_dmat, segs, n, MAXPHYS, &sc->sc_bbuf,
	    BUS_DMA_WAITOK);
	if (error)
		return error;
	error = bus_dmamap_create(sc->sc_dmat, MAXPHYS, SDMMC_MAXNSEGS,
	    MAXPHYS, 0, BUS_DMA_WAITOK, &sc->sc_bmap);
	if (error)
		return error;
	return bus_dmamap_load(sc->sc_dmat, sc->sc_bmap, sc->sc_bbuf, MAXPHYS,
	    NULL, BUS_DMA_WAITOK);
}

static void
nsdh_attach(device_t parent, device_t self, void *aux)
{
	struct nsdh_softc *sc = device_private(self);
	struct mainbus_attach_args *ma = aux;
	struct sdmmcbus_attach_args saa;
	struct bi_record *bi = bootinfo_find(BI_NANO138);
	struct bi_nano138 *n = bootinfo_dataptr(bi);
	char buf[INTR_STRING_BUFSIZE];
	void *ih;

	sc->sc_dev = self;
	sc->sc_bst = ma->ma_st;
	sc->sc_dmat = ma->ma_dmat;
	sc->sc_khz = n->n_clock / 1000;
	mutex_init(&sc->sc_lock, MUTEX_DEFAULT, IPL_SDMMC);
	cv_init(&sc->sc_cv, "nsdh");
	aprint_naive("\n");
	aprint_normal(": nano68k SD host controller\n");
	if (bus_space_map(ma->ma_st, ma->ma_addr, ma->ma_size, 0,
	    &sc->sc_bsh) != 0) {
		aprint_error_dev(self, "couldn't map registers\n");
		return;
	}
	if (nsdh_alloc_buffer(sc) != 0) {
		aprint_error_dev(self, "couldn't allocate the buffer\n");
		return;
	}
	nsdh_host_reset(sc);
	ih = intr_establish(nsdh_intr, sc, ma->ma_irq, IPL_SDMMC, 0);
	if (ih == NULL) {
		aprint_error_dev(self, "couldn't establish interrupt\n");
		return;
	}
	aprint_normal_dev(self, "interrupting at %s\n",
	    intr_string(ih, buf, sizeof(buf)));

	memset(&saa, 0, sizeof(saa));
	saa.saa_busname = "sdmmc";
	saa.saa_sct = &nsdh_functions;
	saa.saa_sch = sc;
	saa.saa_dmat = sc->sc_dmat;
	saa.saa_clkmin = howmany(sc->sc_khz, 512);
	saa.saa_clkmax = sc->sc_khz / 2;
	saa.saa_caps = SMC_CAPS_4BIT_MODE | SMC_CAPS_DMA |
	    SMC_CAPS_MULTI_SEG_DMA | SMC_CAPS_POLLING;
	config_found(self, &saa, NULL, CFARGS_NONE);
}

static int
nsdh_intr(void *arg)
{
	struct nsdh_softc *sc = arg;
	uint32_t st;

	mutex_enter(&sc->sc_lock);
	st = RD(sc, NSDH_STATUS);
	if ((st & NSDH_DONE) == 0) {
		mutex_exit(&sc->sc_lock);
		return 0;
	}
	/* The error bits stay readable until the next command, but DONE ends the interrupt. */
	WR(sc, NSDH_STATUS, NSDH_DONE);
	sc->sc_status = st;
	cv_broadcast(&sc->sc_cv);
	mutex_exit(&sc->sc_lock);
	return 1;
}

/*
 * Stop what the controller does. A command on its way takes up to 250 SD clocks, 2.6 ms at the
 * slowest clock.
 */
static int
nsdh_abort(struct nsdh_softc *sc)
{
	int i;

	WR(sc, NSDH_ABORT, 1);
	for (i = 0; i < 1000; i++) {
		if ((RD(sc, NSDH_STATUS) & NSDH_BUSY) == 0)
			return 0;
		delay(10);
	}
	device_printf(sc->sc_dev, "stays busy\n");
	return EBUSY;
}

static int
nsdh_host_reset(sdmmc_chipset_handle_t sch)
{
	struct nsdh_softc *sc = sch;
	int error;

	mutex_enter(&sc->sc_lock);
	error = nsdh_abort(sc);
	sc->sc_ctrl = NSDH_DIV(255);
	WR(sc, NSDH_CTRL, sc->sc_ctrl);
	WR(sc, NSDH_STATUS, NSDH_ALL);
	mutex_exit(&sc->sc_lock);
	return error;
}

static uint32_t
nsdh_host_ocr(sdmmc_chipset_handle_t sch)
{

	return MMC_OCR_3_2V_3_3V | MMC_OCR_3_3V_3_4V;
}

static int
nsdh_host_maxblklen(sdmmc_chipset_handle_t sch)
{

	return 512;
}

/* No line tells whether a card is there. */
static int
nsdh_card_detect(sdmmc_chipset_handle_t sch)
{

	return 1;
}

static int
nsdh_write_protect(sdmmc_chipset_handle_t sch)
{

	return 0;
}

static int
nsdh_bus_power(sdmmc_chipset_handle_t sch, uint32_t ocr)
{

	return 0;
}

static int
nsdh_bus_clock(sdmmc_chipset_handle_t sch, int khz)
{
	struct nsdh_softc *sc = sch;
	u_int n;

	mutex_enter(&sc->sc_lock);
	sc->sc_ctrl &= NSDH_WIDE;
	if (khz > 0) {
		n = howmany(sc->sc_khz, 2 * khz);
		n = MIN(MAX(n, 1), 256);
		sc->sc_ctrl |= NSDH_CLOCK | NSDH_DIV(n - 1);
		/* One second for data and busy */
		WR(sc, NSDH_LIMIT, sc->sc_khz * 1000 / (2 * n));
	} else
		sc->sc_ctrl |= NSDH_DIV(255);
	WR(sc, NSDH_CTRL, sc->sc_ctrl);
	mutex_exit(&sc->sc_lock);
	return 0;
}

static int
nsdh_bus_width(sdmmc_chipset_handle_t sch, int width)
{
	struct nsdh_softc *sc = sch;

	if (width != 1 && width != 4)
		return EINVAL;
	mutex_enter(&sc->sc_lock);
	if (width == 4)
		sc->sc_ctrl |= NSDH_WIDE;
	else
		sc->sc_ctrl &= ~NSDH_WIDE;
	WR(sc, NSDH_CTRL, sc->sc_ctrl);
	mutex_exit(&sc->sc_lock);
	return 0;
}

static int
nsdh_bus_rod(sdmmc_chipset_handle_t sch, int on)
{

	return on ? ENOTSUP : 0;
}

/*
 * Load the segments of a map. Fails if the controller cannot use them.
 */
static bool
nsdh_load(struct nsdh_softc *sc, bus_dmamap_t map, bus_size_t left)
{
	bus_size_t len;
	int i;

	for (i = 0; i < map->dm_nsegs && left != 0; i++) {
		len = MIN(map->dm_segs[i].ds_len, left);
		/* Only the end of all may lie on half a line. */
		if (i == NSDH_NSEGS ||
		    (map->dm_segs[i].ds_addr & (NSDH_ALIGN - 1)) != 0 ||
		    (len & (len == left ? 7 : NSDH_ALIGN - 1)) != 0)
			return false;
		WR(sc, NSDH_SEG_ADDR(i), map->dm_segs[i].ds_addr);
		WR(sc, NSDH_SEG_LEN(i), len);
		left -= len;
	}
	return left == 0;
}

static int
nsdh_wait(struct nsdh_softc *sc, bool poll, uint32_t *st)
{
	int i, end;

	if (poll) {
		for (i = 0; i < 10 * 1000 * 1000 / 10; i++) {
			*st = RD(sc, NSDH_STATUS);
			if (*st & NSDH_DONE) {
				WR(sc, NSDH_STATUS, NSDH_DONE);
				return 0;
			}
			delay(10);
		}
	} else {
		end = getticks() + 10 * hz;
		while (sc->sc_status == 0 && end - getticks() > 0)
			(void)cv_timedwait(&sc->sc_cv, &sc->sc_lock,
			    end - getticks());
		*st = sc->sc_status;
		if (*st != 0)
			return 0;
	}
	/* Cannot happen as long as the controller's own timeout works. */
	device_printf(sc->sc_dev, "no end, status %#x\n", RD(sc, NSDH_STATUS));
	(void)nsdh_abort(sc);
	WR(sc, NSDH_STATUS, NSDH_ALL);
	return ETIMEDOUT;
}

static void
nsdh_exec_command(sdmmc_chipset_handle_t sch, struct sdmmc_command *cmd)
{
	struct nsdh_softc *sc = sch;
	const bool reading = ISSET(cmd->c_flags, SCF_CMD_READ);
	const bool poll = cold || panicstr != NULL ||
	    ISSET(cmd->c_flags, SCF_POLL);
	bool bounce = false;
	uint32_t c, st;
	int i;

	cmd->c_error = 0;
	mutex_enter(&sc->sc_lock);

	c = cmd->c_opcode & 0x3f;
	if (ISSET(cmd->c_flags, SCF_RSP_PRESENT))
		c |= NSDH_RESP;
	if (ISSET(cmd->c_flags, SCF_RSP_136))
		c |= NSDH_LONG;
	if (ISSET(cmd->c_flags, SCF_RSP_CRC))
		c |= NSDH_CRC;
	if (ISSET(cmd->c_flags, SCF_RSP_IDX))
		c |= NSDH_INDEX;
	if (ISSET(cmd->c_flags, SCF_RSP_BSY))
		c |= NSDH_WAIT;

	if (cmd->c_datalen > 0) {
		if (cmd->c_datalen > MAXPHYS || cmd->c_blklen <= 0 ||
		    cmd->c_datalen % cmd->c_blklen != 0) {
			cmd->c_error = EINVAL;
			goto out;
		}
		c |= NSDH_DATA | (reading ? NSDH_READ : 0);
		WR(sc, NSDH_BLOCKS, cmd->c_blklen << 16 |
		    cmd->c_datalen / cmd->c_blklen);
		/* A line half filled by DMA must not hold anything else. */
		if (cmd->c_dmamap == NULL ||
		    cmd->c_datalen % NSDH_ALIGN != 0 ||
		    !nsdh_load(sc, cmd->c_dmamap, cmd->c_datalen)) {
			bounce = true;
			if (!reading)
				memcpy(sc->sc_bbuf, cmd->c_data,
				    cmd->c_datalen);
			bus_dmamap_sync(sc->sc_dmat, sc->sc_bmap, 0,
			    roundup2(cmd->c_datalen, NSDH_ALIGN), reading ?
			    BUS_DMASYNC_PREREAD : BUS_DMASYNC_PREWRITE);
			(void)nsdh_load(sc, sc->sc_bmap, cmd->c_datalen);
		}
	}

	sc->sc_status = 0;
	WR(sc, NSDH_STATUS, NSDH_ALL);
	WR(sc, NSDH_CTRL, sc->sc_ctrl | (poll ? 0 : NSDH_INTEN));
	WR(sc, NSDH_ARG, cmd->c_arg);
	WR(sc, NSDH_CMD, c);
	cmd->c_error = nsdh_wait(sc, poll, &st);
	WR(sc, NSDH_CTRL, sc->sc_ctrl);
	if (cmd->c_error != 0)
		goto out;

	if (st & (NSDH_NORESP | NSDH_TIMEOUT))
		cmd->c_error = ETIMEDOUT;
	else if (st & (NSDH_BADRESP | NSDH_BADDATA))
		cmd->c_error = EIO;
	else if (st & NSDH_BADSEG)
		cmd->c_error = EINVAL;
	if (cmd->c_error != 0) {
		if (!ISSET(cmd->c_flags, SCF_TOUT_OK) ||
		    (st & NSDH_NORESP) == 0)
			device_printf(sc->sc_dev,
			    "command %d, argument %#x: status %#x\n",
			    cmd->c_opcode, cmd->c_arg, st);
		goto out;
	}
	if (ISSET(cmd->c_flags, SCF_RSP_PRESENT))
		for (i = 0; i < (ISSET(cmd->c_flags, SCF_RSP_136) ? 4 : 1); i++)
			cmd->c_resp[i] = RD(sc, NSDH_RESPONSE(i));
	if (cmd->c_datalen > 0) {
		if (bounce) {
			bus_dmamap_sync(sc->sc_dmat, sc->sc_bmap, 0,
			    roundup2(cmd->c_datalen, NSDH_ALIGN), reading ?
			    BUS_DMASYNC_POSTREAD : BUS_DMASYNC_POSTWRITE);
			if (reading)
				memcpy(cmd->c_data, sc->sc_bbuf,
				    cmd->c_datalen);
		}
		cmd->c_resid = 0;
	}
out:
	SET(cmd->c_flags, SCF_ITSDONE);
	mutex_exit(&sc->sc_lock);
}

static void
nsdh_card_enable_intr(sdmmc_chipset_handle_t sch, int enable)
{
}

static void
nsdh_card_intr_ack(sdmmc_chipset_handle_t sch)
{
}
