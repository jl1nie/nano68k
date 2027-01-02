/*
 * nano68k on the Tang Console 138K: our boot record and devices.
 * Contract: docs/system/m138k-devices.md
 */
#ifndef _VIRT68K_N138REG_H_
#define _VIRT68K_N138REG_H_

#define	BI_NANO138		0x86e8	/* struct bi_nano138 */

struct bi_nano138 {
	uint32_t	n_version;	/* 1 */
	uint32_t	n_clock;	/* CPU clock in Hz */
	uint32_t	n_serial, n_serial_irq;
	uint32_t	n_sd, n_sd_irq;
	uint32_t	n_fb, n_fb_size;
};

#define	N138_REGSIZE		0x1000

/* Serial port. All registers of both devices take 32-bit accesses only. */
#define	NSER_DATA		0x00
#define	NSER_STATUS		0x04
#define	 NSER_RXRDY		0x01
#define	 NSER_TXROOM		0x02
#define	 NSER_TXIDLE		0x04
#define	 NSER_OVERRUN		0x08	/* write 1 to clear */
#define	 NSER_FRAMING		0x10	/* write 1 to clear */
#define	NSER_ENABLE		0x08
#define	 NSER_RXINT		0x01
#define	 NSER_TXINT		0x02	/* FIFO at most half full */
#define	NSER_DIVISOR		0x0c

/* SD host controller */
#define	NSDH_CTRL		0x00
#define	 NSDH_WIDE		0x0001
#define	 NSDH_INTEN		0x0002
#define	 NSDH_CLOCK		0x0004
#define	 NSDH_DIV(n)		((n) << 8)	/* CPU clock / (2 * (n + 1)) */
#define	NSDH_ARG		0x04
#define	NSDH_CMD		0x08
#define	 NSDH_RESP		0x0040
#define	 NSDH_LONG		0x0080
#define	 NSDH_CRC		0x0100
#define	 NSDH_INDEX		0x0200
#define	 NSDH_WAIT		0x0400
#define	 NSDH_DATA		0x0800
#define	 NSDH_READ		0x1000
#define	NSDH_STATUS		0x0c
#define	 NSDH_BUSY		0x01
#define	 NSDH_DONE		0x02
#define	 NSDH_NORESP		0x04
#define	 NSDH_BADRESP		0x08
#define	 NSDH_TIMEOUT		0x10
#define	 NSDH_BADDATA		0x20
#define	 NSDH_BADSEG		0x40
#define	 NSDH_ALL		0x7e	/* write 1 to clear */
#define	NSDH_RESPONSE(i)	(0x10 + 4 * (i))
#define	NSDH_BLOCKS		0x20	/* length << 16 | count */
#define	NSDH_LIMIT		0x24	/* timeout in SD clocks */
#define	NSDH_COUNT		0x28
#define	NSDH_ABORT		0x2c
#define	NSDH_SEG_ADDR(i)	(0x100 + 8 * (i))
#define	NSDH_SEG_LEN(i)		(0x104 + 8 * (i))
#define	NSDH_NSEGS		32
#define	NSDH_ALIGN		16	/* of addresses and lengths; one cache line */

#ifdef _KERNEL
void	nser_cnattach(bus_space_tag_t, bus_space_handle_t);
#endif

#endif
