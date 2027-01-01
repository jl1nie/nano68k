/*
 * SD card of the nano68k system, in SPI mode, as the machine-independent disk "ld".
 * Commands go byte by byte; the hardware moves blocks with CRC and interrupts once per
 * block. The 138K has sdhost.c instead.
 */
#include "opt_nano138.h"
#ifndef NANO138
#include "rnd.h"

#include <sys/param.h>
#include <sys/systm.h>
#include <sys/buf.h>
#include <sys/callout.h>
#include <sys/device.h>
#include <sys/disk.h>
#include <sys/kernel.h>
#if NRND > 0
#include <sys/rnd.h>
#endif

#include <dev/ldvar.h>

#include <machine/cpu.h>
#include <machine/autoconf.h>
#include <machine/nanoreg.h>
#include <nano68k/nano68k/isr.h>

#define SD_BLOCK	512
#define SD_TRIES	3

/* Commands and their responses. */
#define CMD_RESET	0
#define CMD_IFCOND	8
#define CMD_CSD		9
#define CMD_STATUS	13
#define CMD_BLOCKLEN	16
#define CMD_READ	17
#define CMD_WRITE	24
#define CMD_APP		55
#define CMD_OCR		58
#define CMD_CRC		59
#define ACMD_START	41
#define R1_IDLE		0x01
#define TOKEN_DATA	0xfe

struct sdcard_softc {
	struct ld_softc sc_ld;		/* must be first */
	struct callout sc_timeout;
	struct buf *sc_bp;		/* transfer under way */
	caddr_t sc_data;		/* next block */
	u_int32_t sc_blkno;
	int sc_left;			/* blocks still to do */
	int sc_write;
	int sc_tries;
	int sc_bytes;			/* card takes byte addresses */
	u_int16_t sc_ctrl;		/* clock setting */
};

static int	sdcard_match(struct device *, struct cfdata *, void *);
static void	sdcard_attach(struct device *, struct device *, void *);
static int	sdcard_start(struct ld_softc *, struct buf *);
static int	sdcard_dump(struct ld_softc *, void *, int, int);
static int	sdcard_intr(void *);
static void	sdcard_timeout(void *);

const struct cfattach ld_sdcard_ca = {
	sizeof(struct sdcard_softc), sdcard_match, sdcard_attach
};

#define REG(off)	REG2(SD_BASE, off)

static __inline int
sd_byte(int out)
{

	REG(SD_DATA) = out;
	REG(SD_CMD) = SD_BYTE;
	while (REG(SD_STATUS) & SD_BUSY)
		;
	return (REG(SD_DATA));
}

/* Deselect the card and give it eight clocks to let go of the line. */
static void
sd_off(struct sdcard_softc *sc)
{

	REG(SD_CTRL) = sc->sc_ctrl;
	(void)sd_byte(0xff);
}

/*
 * Send a command and return the first byte of the response, 0xff if there is none.
 * The card stays selected.
 */
static int
sd_cmd(struct sdcard_softc *sc, int cmd, u_int32_t arg)
{
	u_int8_t msg[5], crc;
	int i, j, r;

	msg[0] = 0x40 | cmd;
	msg[1] = arg >> 24;
	msg[2] = arg >> 16;
	msg[3] = arg >> 8;
	msg[4] = arg;
	REG(SD_CTRL) = sc->sc_ctrl | SD_SELECT;
	(void)sd_byte(0xff);
	crc = 0;				/* CRC7 in bits 7:1 */
	for (i = 0; i < 5; i++) {
		(void)sd_byte(msg[i]);
		crc ^= msg[i];
		for (j = 0; j < 8; j++)
			crc = (crc << 1) ^ ((crc & 0x80) ? 0x12 : 0);
	}
	(void)sd_byte(crc | 1);
	for (i = 0; i < 10; i++)
		if (((r = sd_byte(0xff)) & 0x80) == 0)
			break;
	return (r);
}

static int
sd_simple(struct sdcard_softc *sc, int cmd, u_int32_t arg)
{
	int r;

	r = sd_cmd(sc, cmd, arg);
	sd_off(sc);
	return (r);
}

/*
 * Start the card from any state. Returns 0 if it can be used.
 */
static int
sd_init(struct sdcard_softc *sc)
{
	u_int32_t hcs;
	int i, j, r;

	REG(SD_CMD) = SD_ABORT;
	sc->sc_ctrl = SD_CLOCK(cpu_hz / 800000);	/* at most 400 kHz */
	for (i = 0; i < 10; i++)
		sd_off(sc);
	for (i = 0; sd_simple(sc, CMD_RESET, 0) != R1_IDLE; i++)
		if (i == 10)
			return (ENXIO);
	/* Version 2 cards know this command and then offer block addresses. */
	hcs = 0;
	/* Some cards reject the next command if a response was not read to its end. */
	if (sd_cmd(sc, CMD_IFCOND, 0x1aa) == R1_IDLE) {
		hcs = 0x40000000;
		for (j = 0; j < 4; j++)
			(void)sd_byte(0xff);
	}
	sd_off(sc);
	for (i = 0;; i++) {
		(void)sd_simple(sc, CMD_APP, 0);
		if (sd_simple(sc, ACMD_START, hcs) == 0)
			break;
		/* A rejected command is worth another try, as in the boot ROM. */
		if (i == 1000)
			return (EIO);
		DELAY(1000);
	}
	/* Let the card check commands and written data. */
	if (sd_simple(sc, CMD_CRC, 1) != 0)
		return (EIO);
	r = sd_cmd(sc, CMD_OCR, 0);
	sc->sc_bytes = (sd_byte(0xff) & 0x40) == 0;
	for (j = 0; j < 3; j++)
		(void)sd_byte(0xff);
	sd_off(sc);
	if (r != 0)
		return (EIO);
	if (sc->sc_bytes && sd_simple(sc, CMD_BLOCKLEN, SD_BLOCK) != 0)
		return (EIO);
	sc->sc_ctrl = SD_CLOCK(0);
	return (0);
}

/*
 * Capacity in blocks from the card-specific data, 0 on failure.
 */
static u_int32_t
sd_capacity(struct sdcard_softc *sc)
{
	u_int8_t csd[18];
	u_int16_t crc;
	u_int32_t size;
	int i, j, shift;

	if (sd_cmd(sc, CMD_CSD, 0) != 0) {
		sd_off(sc);
		return (0);
	}
	for (i = 0; (j = sd_byte(0xff)) == 0xff && i < 20000; i++)
		;
	if (j == TOKEN_DATA)
		for (i = 0; i < 18; i++)
			csd[i] = sd_byte(0xff);
	sd_off(sc);
	if (j != TOKEN_DATA)
		return (0);
	for (crc = 0, i = 0; i < 18; i++) {
		crc ^= csd[i] << 8;
		for (j = 0; j < 8; j++)
			crc = (crc << 1) ^ ((crc & 0x8000) ? 0x1021 : 0);
	}
	if (crc != 0)
		return (0);
	switch (csd[0] >> 6) {
	case 0:			/* (size + 1) << (mult + 2) blocks of 2^len */
		size = (csd[6] & 3) << 10 | csd[7] << 2 | csd[8] >> 6;
		shift = ((csd[9] & 3) << 1 | csd[10] >> 7) + 2 +
		    (csd[5] & 15) - 9;
		return ((size + 1) << shift);
	case 1:			/* units of 512 KiB */
		size = (csd[7] & 0x3f) << 16 | csd[8] << 8 | csd[9];
		return ((size + 1) << 10);
	}
	return (0);
}

/*
 * Give the current block to the card and hardware. Returns 0 once the hardware works on it.
 */
static int
sd_begin(struct sdcard_softc *sc, int intr)
{
	volatile u_int32_t *buf;
	u_int32_t *p;
	int i;

	if (sd_cmd(sc, sc->sc_write ? CMD_WRITE : CMD_READ,
	    sc->sc_bytes ? sc->sc_blkno * SD_BLOCK : sc->sc_blkno) != 0) {
		sd_off(sc);
		return (EIO);
	}
	if (sc->sc_write) {
		(void)sd_byte(0xff);
		buf = &REG4(SD_BASE, SD_BUFFER);
		p = (u_int32_t *)sc->sc_data;
		for (i = 0; i < SD_BLOCK / 4; i++)
			*buf++ = *p++;
		REG(SD_DATA) = TOKEN_DATA;
	}
	REG(SD_STATUS) = SD_DONE;		/* left by the last byte */
	if (intr)
		REG(SD_CTRL) = sc->sc_ctrl | SD_SELECT | SD_INTR;
	REG(SD_CMD) = sc->sc_write ? SD_WRITE : SD_READ;
	return (0);
}

/*
 * The hardware is done with a block. Returns 0 if it was transferred correctly.
 */
static int
sd_finish(struct sdcard_softc *sc)
{
	volatile u_int32_t *buf;
	u_int32_t *p;
	const char *what = "transfer";
	int bad, i;

	bad = REG(SD_STATUS) & (SD_BADCRC | SD_BADTOKEN);
	if (!bad && !sc->sc_write) {
		buf = &REG4(SD_BASE, SD_BUFFER);
		p = (u_int32_t *)sc->sc_data;
		for (i = 0; i < SD_BLOCK / 4; i++)
			*p++ = *buf++;
	}
	sd_off(sc);
	if (!bad && sc->sc_write) {
		/* Errors while programming show up only here. */
		bad = sd_cmd(sc, CMD_STATUS, 0);
		bad |= sd_byte(0xff);
		sd_off(sc);
		what = "programming";
	}
	if (bad)
		printf("%s: %s error 0x%x, %s block %u\n",
		    sc->sc_ld.sc_dv.dv_xname, what, bad,
		    sc->sc_write ? "writing" : "reading", sc->sc_blkno);
	return (bad ? EIO : 0);
}

/*
 * Start the current block, trying again after failures. Returns nonzero if it is hopeless.
 */
static int
sd_try(struct sdcard_softc *sc, int intr)
{

	while (sc->sc_tries < SD_TRIES) {
		sc->sc_tries++;
		if (sc->sc_tries == SD_TRIES && sd_init(sc) != 0)
			break;
		if (sd_begin(sc, intr) == 0)
			return (0);
	}
	return (EIO);
}

static void
sd_next(struct sdcard_softc *sc)
{

	sc->sc_data += SD_BLOCK;
	sc->sc_blkno++;
	sc->sc_left--;
	sc->sc_tries = 0;
}

/*
 * Continue the transfer, or hand it back. Called at splbio.
 */
static void
sdcard_continue(struct sdcard_softc *sc)
{
	struct buf *bp = sc->sc_bp;

	if (sc->sc_left != 0 && sd_try(sc, 1) == 0) {
		callout_reset(&sc->sc_timeout, hz, sdcard_timeout, sc);
		return;
	}
	bp->b_resid = sc->sc_left * SD_BLOCK;
	if (sc->sc_left != 0) {
		bp->b_flags |= B_ERROR;
		bp->b_error = EIO;
	}
	sc->sc_bp = NULL;
	lddone(&sc->sc_ld, bp);
}

static int
sdcard_start(struct ld_softc *ld, struct buf *bp)
{
	struct sdcard_softc *sc = (struct sdcard_softc *)ld;
	int s;

	s = splbio();
	sc->sc_bp = bp;
	sc->sc_data = bp->b_data;
	sc->sc_blkno = bp->b_rawblkno;
	sc->sc_left = bp->b_bcount / SD_BLOCK;
	sc->sc_write = (bp->b_flags & B_READ) == 0;
	sc->sc_tries = 0;
	sdcard_continue(sc);
	splx(s);
	return (0);
}

static int
sdcard_intr(void *arg)
{
	struct sdcard_softc *sc = arg;

	if ((REG(SD_CTRL) & SD_INTR) == 0 || (REG(SD_STATUS) & SD_DONE) == 0)
		return (0);
	callout_stop(&sc->sc_timeout);
	if (sd_finish(sc) == 0)
		sd_next(sc);
	sdcard_continue(sc);
	return (1);
}

static void
sdcard_timeout(void *arg)
{
	struct sdcard_softc *sc = arg;
	int s;

	s = splbio();
	/* The interrupt may have come first and started another block. */
	if (sc->sc_bp != NULL && !callout_pending(&sc->sc_timeout)) {
		printf("%s: timeout, block %u\n", sc->sc_ld.sc_dv.dv_xname,
		    sc->sc_blkno);
		REG(SD_CMD) = SD_ABORT;
		sd_off(sc);
		sdcard_continue(sc);
	}
	splx(s);
}

/*
 * Write blocks of a crash dump without interrupts.
 */
static int
sdcard_dump(struct ld_softc *ld, void *data, int blkno, int blkcnt)
{
	struct sdcard_softc *sc = (struct sdcard_softc *)ld;
	int i;

	REG(SD_CMD) = SD_ABORT;
	callout_stop(&sc->sc_timeout);
	sc->sc_data = data;
	sc->sc_blkno = blkno;
	sc->sc_left = blkcnt;
	sc->sc_write = 1;
	sc->sc_tries = 0;
	while (sc->sc_left != 0) {
		if (sd_try(sc, 0) != 0)
			return (EIO);
		for (i = 0; REG(SD_STATUS) & SD_BUSY; i++) {
			if (i == 100000) {
				REG(SD_CMD) = SD_ABORT;
				break;
			}
			DELAY(10);
		}
		if (i == 100000)
			sd_off(sc);
		else if (sd_finish(sc) == 0)
			sd_next(sc);
	}
	return (0);
}

static int
sdcard_match(struct device *parent, struct cfdata *cf, void *aux)
{
	struct mainbus_attach_args *ma = aux;

	return (strcmp(ma->ma_name, "ld") == 0);
}

static void
sdcard_attach(struct device *parent, struct device *self, void *aux)
{
	struct sdcard_softc *sc = (struct sdcard_softc *)self;
	struct ld_softc *ld = &sc->sc_ld;
	struct mainbus_attach_args *ma = aux;
	int error;

	callout_init(&sc->sc_timeout);
	if ((error = sd_init(sc)) != 0) {
		printf(": %s\n", error == ENXIO ? "no card" :
		    "card does not start");
	} else if ((ld->sc_secperunit = sd_capacity(sc)) == 0)
		printf(": unknown capacity\n");
	else {
		printf(": SD card, %s addresses\n",
		    sc->sc_bytes ? "byte" : "block");
		ld->sc_flags = LDF_ENABLED;
	}
	ld->sc_secsize = SD_BLOCK;
	ld->sc_maxxfer = MAXPHYS;
	ld->sc_maxqueuecnt = 1;
	ld->sc_start = sdcard_start;
	ld->sc_dump = sdcard_dump;
	isrlink_autovec(sdcard_intr, sc, ma->ma_ilvl, ISRPRI_BIO);
	ldattach(ld);
}
#endif /* !NANO138 */
