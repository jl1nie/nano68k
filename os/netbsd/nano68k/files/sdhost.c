/*
 * SD card of the 138K, in its native mode, as the machine-independent disk "ld". The controller
 * moves up to 128 blocks per command between card and RAM by itself.
 */
#include "opt_nano138.h"
#ifdef NANO138
#include "rnd.h"

#include <sys/param.h>
#include <sys/systm.h>
#include <sys/buf.h>
#include <sys/callout.h>
#include <sys/device.h>
#include <sys/disk.h>
#include <sys/kernel.h>
#include <sys/malloc.h>
#if NRND > 0
#include <sys/rnd.h>
#endif

#include <uvm/uvm_extern.h>

#include <dev/ldvar.h>

#include <m68k/cacheops.h>
#include <machine/cpu.h>
#include <machine/autoconf.h>
#include <machine/nanoreg.h>
#include <nano68k/nano68k/isr.h>

#define SD_BLOCK	512
#define SD_LINE		16		/* of the data cache; DMA works in these */
#define SD_TRIES	3

/* Commands with their kind of response */
#define R1		(SD_RESP | SD_CRC | SD_INDEX)
#define R1B		(R1 | SD_WAIT)
#define R2		(SD_RESP | SD_LONG | SD_CRC)
#define R3		SD_RESP
#define CMD_RESET	0
#define CMD_CID		(2 | R2)
#define CMD_ADDRESS	(3 | R1)
#define CMD_BUSWIDTH	(6 | R1)	/* after CMD_APP */
#define CMD_SELECT	(7 | R1B)
#define CMD_IFCOND	(8 | R1)
#define CMD_CSD		(9 | R2)
#define CMD_STOP	(12 | R1B)
#define CMD_STATUS	(13 | R1)
#define CMD_BLOCKLEN	(16 | R1)
#define CMD_READ	(17 | R1 | SD_DATA | SD_FROMCARD)
#define CMD_WRITE	(24 | R1 | SD_DATA)
#define CMD_START	(41 | R3)	/* after CMD_APP */
#define CMD_APP		(55 | R1)
#define CMD_MULTI	1		/* added to read and write */

#define OCR_READY	0x80000000
#define OCR_BLOCKS	0x40000000	/* block addresses */
#define OCR_VOLTAGE	0x00300000	/* 3.2 to 3.4 V */
#define CARD_ERRORS	0xfd398008	/* in the card's status */
#define CARD_RANGE	0x80000000	/* also after reading the last block */

struct sdhost_softc {
	struct ld_softc sc_ld;		/* must be first */
	struct callout sc_timeout;
	struct buf *sc_bp;		/* request under way */
	caddr_t sc_data;
	u_int32_t sc_blkno;
	int sc_blocks;
	int sc_write;
	int sc_tries;
	int sc_stopping;		/* the running command is CMD_STOP */
	int sc_bad;			/* what went wrong before it */
	int sc_bytes;			/* card takes byte addresses */
	u_int32_t sc_rca;
	u_int32_t sc_ctrl;
	caddr_t sc_bounce;		/* for buffers off a line's start */
};

static int	sdhost_match(struct device *, struct cfdata *, void *);
static void	sdhost_attach(struct device *, struct device *, void *);
static int	sdhost_start(struct ld_softc *, struct buf *);
static int	sdhost_dump(struct ld_softc *, void *, int, int);
static int	sdhost_intr(void *);
static void	sdhost_timeout(void *);

const struct cfattach ld_sdcard_ca = {
	sizeof(struct sdhost_softc), sdhost_match, sdhost_attach
};

#define REG(off)	REG4(SD_BASE, off)

/*
 * Wait for the end of a command. Returns the error bits. The controller itself gives up after
 * SD_LIMIT, so the end always comes.
 */
static u_int32_t
sd_wait(void)
{
	u_int32_t st;

	while (((st = REG(SD_STATUS)) & SD_DONE) == 0)
		;
	REG(SD_STATUS) = SD_DONE;
	return (st & SD_ERRORS);
}

static u_int32_t
sd_cmd(struct sdhost_softc *sc, u_int32_t cmd, u_int32_t arg)
{

	REG(SD_CTRL) = sc->sc_ctrl;
	REG(SD_ARG) = arg;
	REG(SD_CMD) = cmd;
	return (sd_wait());
}

static void
sd_abort(void)
{

	REG(SD_ABORT) = 1;
	while (REG(SD_STATUS) & SD_BUSY)
		;
	REG(SD_STATUS) = SD_DONE;
}

/*
 * Start the card from any state. Returns 0 if it can be used. Leaves its CSD in csd, low
 * bits first, without the last eight.
 */
static int
sd_init(struct sdhost_softc *sc, u_int32_t *csd)
{
	u_int32_t want, n;
	int i;

	sd_abort();
	n = cpu_hz / 800000;			/* at most 400 kHz */
	sc->sc_ctrl = SD_CLOCK(n) | SD_CLOCKON;
	REG(SD_CTRL) = sc->sc_ctrl;
	REG(SD_LIMIT) = cpu_hz / 2 / (n + 1);	/* one second */
	DELAY(1000);
	(void)sd_cmd(sc, CMD_RESET, 0);
	/* Version 2 cards know this command and may use block addresses. */
	want = OCR_VOLTAGE;
	if (sd_cmd(sc, CMD_IFCOND, 0x1aa) == 0)
		want |= OCR_BLOCKS;
	for (i = 0;; i++) {
		if (sd_cmd(sc, CMD_APP, 0) != 0 || sd_cmd(sc, CMD_START, want) != 0)
			return (i == 0 ? ENXIO : EIO);
		if (REG(SD_RESPONSE(0)) & OCR_READY)
			break;
		if (i == 1000)
			return (EIO);
		DELAY(1000);
	}
	sc->sc_bytes = (REG(SD_RESPONSE(0)) & OCR_BLOCKS) == 0;
	if (sd_cmd(sc, CMD_CID, 0) != 0 || sd_cmd(sc, CMD_ADDRESS, 0) != 0)
		return (EIO);
	sc->sc_rca = REG(SD_RESPONSE(0)) & 0xffff0000;
	if (sd_cmd(sc, CMD_CSD, sc->sc_rca) != 0)
		return (EIO);
	for (i = 0; i < 4; i++)
		csd[i] = REG(SD_RESPONSE(i));
	if (sd_cmd(sc, CMD_SELECT, sc->sc_rca) != 0 ||
	    sd_cmd(sc, CMD_APP, sc->sc_rca) != 0 ||
	    sd_cmd(sc, CMD_BUSWIDTH, 2) != 0 ||
	    (sc->sc_bytes && sd_cmd(sc, CMD_BLOCKLEN, SD_BLOCK) != 0))
		return (EIO);
	/* Half the CPU clock, at most 25 MHz. */
	sc->sc_ctrl = SD_CLOCK(0) | SD_CLOCKON | SD_WIDE;
	REG(SD_CTRL) = sc->sc_ctrl;
	REG(SD_LIMIT) = cpu_hz / 2;
	return (0);
}

static u_int32_t
sd_capacity(u_int32_t *csd)
{
	u_int32_t size;

	switch (csd[3] >> 22 & 3) {
	case 0:			/* (size + 1) << (mult + 2) blocks of 2^len */
		size = (csd[2] & 3) << 10 | csd[1] >> 22;
		return ((size + 1) << ((csd[1] >> 7 & 7) + 2 + (csd[2] >> 8 & 15) - 9));
	case 1:			/* units of 512 KiB */
		return (((csd[1] >> 8 & 0x3fffff) + 1) << 10);
	}
	return (0);
}

/*
 * Tell the controller where the data is. The data cache does not see its accesses, so the pages
 * are written back and dropped before; they start and end on a line, so nothing else shares
 * one with data from the card.
 */
static void
sd_map(caddr_t data, int left)
{
	paddr_t pa;
	int i, n;

	for (i = 0; left != 0; i++) {
		n = min(left, NBPG - ((u_long)data & PGOFSET));
		pa = kvtop(data);
		DCFP_40(trunc_page(pa));
		REG(SD_SEGADDR(i)) = pa;
		REG(SD_SEGLEN(i)) = n;
		data += n;
		left -= n;
	}
}

static void
sd_unmap(caddr_t data, int left)
{
	int n;

	for (; left != 0; data += n, left -= n) {
		n = min(left, NBPG - ((u_long)data & PGOFSET));
		DCFP_40(trunc_page(kvtop(data)));
	}
}

static __inline caddr_t
sd_buffer(struct sdhost_softc *sc)
{

	return (((u_long)sc->sc_data & (SD_LINE - 1)) ? sc->sc_bounce : sc->sc_data);
}

/*
 * Give the request to the card, trying again after failures. Returns nonzero if it is hopeless.
 */
static int
sd_try(struct sdhost_softc *sc, int intr)
{
	u_int32_t csd[4];
	int bytes = sc->sc_blocks * SD_BLOCK;

	if (sc->sc_tries == SD_TRIES)
		return (EIO);
	if (++sc->sc_tries == SD_TRIES && sd_init(sc, csd) != 0)
		return (EIO);
	if (sc->sc_write && sd_buffer(sc) != sc->sc_data)
		bcopy(sc->sc_data, sc->sc_bounce, bytes);
	sd_map(sd_buffer(sc), bytes);
	sc->sc_stopping = 0;
	sc->sc_bad = 0;
	REG(SD_BLOCKS) = SD_BLOCK << 16 | sc->sc_blocks;
	REG(SD_CTRL) = sc->sc_ctrl | (intr ? SD_INTR : 0);
	REG(SD_ARG) = sc->sc_bytes ? sc->sc_blkno * SD_BLOCK : sc->sc_blkno;
	REG(SD_CMD) = (sc->sc_write ? CMD_WRITE : CMD_READ) +
	    (sc->sc_blocks > 1 ? CMD_MULTI : 0);
	return (0);
}

/*
 * A command of the request has ended with the status st. Returns -1 if another one was started,
 * 0 if all data was moved correctly.
 */
static int
sd_step(struct sdhost_softc *sc, u_int32_t st, int intr)
{
	u_int32_t bad = st & SD_ERRORS, card = 0;

	if ((st & SD_NORESP) == 0)
		card = REG(SD_RESPONSE(0)) &
		    (sc->sc_stopping ? CARD_ERRORS & ~CARD_RANGE : CARD_ERRORS);
	if (!sc->sc_stopping) {
		sc->sc_bad = bad | card;
		if (sc->sc_blocks > 1 && (st & SD_NORESP) == 0) {
			sc->sc_stopping = 1;
			REG(SD_CTRL) = sc->sc_ctrl | (intr ? SD_INTR : 0);
			REG(SD_ARG) = 0;
			REG(SD_CMD) = CMD_STOP;
			return (-1);
		}
	} else if (sc->sc_bad == 0)
		sc->sc_bad = bad | card;
	REG(SD_CTRL) = sc->sc_ctrl;
	/* Errors while programming show up only here. */
	if (sc->sc_write && sc->sc_bad == 0)
		sc->sc_bad = sd_cmd(sc, CMD_STATUS, sc->sc_rca) |
		    (REG(SD_RESPONSE(0)) & CARD_ERRORS & ~CARD_RANGE);
	if (sc->sc_bad != 0) {
		printf("%s: error 0x%x %s %d blocks at %u\n",
		    sc->sc_ld.sc_dv.dv_xname, sc->sc_bad,
		    sc->sc_write ? "writing" : "reading", sc->sc_blocks,
		    sc->sc_blkno);
		return (EIO);
	}
	if (!sc->sc_write) {
		sd_unmap(sd_buffer(sc), sc->sc_blocks * SD_BLOCK);
		if (sd_buffer(sc) != sc->sc_data)
			bcopy(sc->sc_bounce, sc->sc_data, sc->sc_blocks * SD_BLOCK);
	}
	return (0);
}

/*
 * Hand the request back. Called at splbio.
 */
static void
sdhost_done(struct sdhost_softc *sc, int error)
{
	struct buf *bp = sc->sc_bp;

	bp->b_resid = 0;
	if (error) {
		bp->b_resid = bp->b_bcount;
		bp->b_flags |= B_ERROR;
		bp->b_error = error;
	}
	sc->sc_bp = NULL;
	lddone(&sc->sc_ld, bp);
}

static void
sdhost_go(struct sdhost_softc *sc)
{

	if (sd_try(sc, 1) != 0)
		sdhost_done(sc, EIO);
	else
		callout_reset(&sc->sc_timeout, 5 * hz, sdhost_timeout, sc);
}

static int
sdhost_start(struct ld_softc *ld, struct buf *bp)
{
	struct sdhost_softc *sc = (struct sdhost_softc *)ld;
	int s;

	s = splbio();
	sc->sc_bp = bp;
	sc->sc_data = bp->b_data;
	sc->sc_blkno = bp->b_rawblkno;
	sc->sc_blocks = bp->b_bcount / SD_BLOCK;
	sc->sc_write = (bp->b_flags & B_READ) == 0;
	sc->sc_tries = 0;
	sdhost_go(sc);
	splx(s);
	return (0);
}

static int
sdhost_intr(void *arg)
{
	struct sdhost_softc *sc = arg;
	u_int32_t st = REG(SD_STATUS);
	int error;

	if ((st & SD_DONE) == 0 || sc->sc_bp == NULL)
		return (0);
	REG(SD_STATUS) = SD_DONE;
	if ((error = sd_step(sc, st, 1)) < 0)
		return (1);
	callout_stop(&sc->sc_timeout);
	if (error)
		sdhost_go(sc);
	else
		sdhost_done(sc, 0);
	return (1);
}

/*
 * Cannot happen as long as the controller's own timeout works.
 */
static void
sdhost_timeout(void *arg)
{
	struct sdhost_softc *sc = arg;
	int s;

	s = splbio();
	/* The interrupt may have come first and started another request. */
	if (sc->sc_bp != NULL && !callout_pending(&sc->sc_timeout)) {
		printf("%s: timeout, status 0x%x\n", sc->sc_ld.sc_dv.dv_xname,
		    REG(SD_STATUS));
		REG(SD_CTRL) = sc->sc_ctrl;
		sd_abort();
		sdhost_go(sc);
	}
	splx(s);
}

/*
 * Write blocks of a crash dump without interrupts.
 */
static int
sdhost_dump(struct ld_softc *ld, void *data, int blkno, int blkcnt)
{
	struct sdhost_softc *sc = (struct sdhost_softc *)ld;
	int error;

	callout_stop(&sc->sc_timeout);
	REG(SD_CTRL) = sc->sc_ctrl;
	sd_abort();
	sc->sc_data = data;
	sc->sc_blkno = blkno;
	sc->sc_blocks = blkcnt;
	sc->sc_write = 1;
	sc->sc_tries = 0;
	do {
		if (sd_try(sc, 0) != 0)
			return (EIO);
		while ((error = sd_step(sc, sd_wait(), 0)) < 0)
			;
	} while (error);
	return (0);
}

static int
sdhost_match(struct device *parent, struct cfdata *cf, void *aux)
{
	struct mainbus_attach_args *ma = aux;

	return (strcmp(ma->ma_name, "ld") == 0);
}

static void
sdhost_attach(struct device *parent, struct device *self, void *aux)
{
	struct sdhost_softc *sc = (struct sdhost_softc *)self;
	struct ld_softc *ld = &sc->sc_ld;
	struct mainbus_attach_args *ma = aux;
	u_int32_t csd[4];
	int error;

	callout_init(&sc->sc_timeout);
	/* Whole pages, so it starts on a line. */
	sc->sc_bounce = malloc(MAXPHYS, M_DEVBUF, M_NOWAIT);
	if (sc->sc_bounce == NULL || ((u_long)sc->sc_bounce & (SD_LINE - 1)) != 0)
		printf(": no buffer\n");
	else if ((error = sd_init(sc, csd)) != 0)
		printf(": %s\n", error == ENXIO ? "no card" :
		    "card does not start");
	else if ((ld->sc_secperunit = sd_capacity(csd)) == 0)
		printf(": unknown capacity\n");
	else {
		printf(": SD card, 4 lines, %d.%02d MHz, %s addresses\n",
		    cpu_hz / 2000000, cpu_hz / 20000 % 100,
		    sc->sc_bytes ? "byte" : "block");
		ld->sc_flags = LDF_ENABLED;
	}
	ld->sc_secsize = SD_BLOCK;
	ld->sc_maxxfer = MAXPHYS;
	ld->sc_maxqueuecnt = 1;
	ld->sc_start = sdhost_start;
	ld->sc_dump = sdhost_dump;
	isrlink_autovec(sdhost_intr, sc, ma->ma_ilvl, ISRPRI_BIO);
	ldattach(ld);
}
#endif /* NANO138 */
