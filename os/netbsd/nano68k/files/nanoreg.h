/*
 * Registers and boot information of the nano68k system.
 * Specification: docs/system/nano.md
 */
#ifndef _NANO68K_NANOREG_H_
#define _NANO68K_NANOREG_H_

#define SYS_BASE	0x40000000	/* system registers */
#define  SYS_ID		0x00		/*  machine ID */
#define   SYS_ID_NANO	0x4e32
#define  SYS_VERSION	0x02
#define  SYS_PROGRESS	0x06		/*  shown on the LEDs */
#define  SYS_RESET	0x08
#define   SYS_RESET_KEY	0x5253

#define TIMER_BASE	0x40010000
#define  TIMER_COUNT	0x00		/*  long; high half latches low */
#define  TIMER_PERIOD	0x08		/*  long; low half restarts */
#define  TIMER_STATUS	0x0c
#define   TIMER_TICK	0x0001
#define   TIMER_MISSED	0x0002
#define  TIMER_ENABLE	0x0e

#define SIO_BASE	0x40020000
#define  SIO_DATA	0x00
#define  SIO_STATUS	0x02
#define   SIO_RXRDY	0x0001
#define   SIO_TXROOM	0x0002
#define   SIO_TXIDLE	0x0004
#define   SIO_OVERRUN	0x0008		/*   write 1 to clear */
#define   SIO_FRAMING	0x0010		/*   write 1 to clear */
#define  SIO_ENABLE	0x04
#define   SIO_RXINT	0x0001
#define   SIO_TXINT	0x0002		/*   send FIFO at most half full */
#define  SIO_DIVISOR	0x06

#define SD_BASE		0x40030000
#define  SD_CTRL	0x00
#define   SD_SELECT	0x0001
#define   SD_INTR	0x0002
#define   SD_CLOCK(n)	((n) << 8)	/*   CPU clock / (2(n+1)) */
#define  SD_CMD		0x02
#define   SD_ABORT	0
#define   SD_BYTE	1
#define   SD_READ	2
#define   SD_WRITE	3
#define  SD_STATUS	0x04
#define   SD_BUSY	0x0001
#define   SD_DONE	0x0002		/*   write 1 to clear */
#define   SD_BADCRC	0x0004
#define   SD_BADTOKEN	0x0008
#define  SD_DATA	0x06
#define  SD_BUFFER	0x200		/*  512 bytes */

#define VIDEO_BASE	0x40040000
#define  VIDEO_CTRL	0x00
#define   VIDEO_ON	0x0001
#define   VIDEO_2BIT	0x0004
#define  VIDEO_START	0x02		/*  address / 128 */

#define FB_WINDOW	0x44000000	/* the RAM again, seen through TT0 */
#define FB_SIZE		0x40000		/* taken from the top of RAM */

/* Left by the boot ROM; address in %a0, magic in %d0. */
#define BOOTINFO_MAGIC	0x4e36384b
#define BOOTINFO_VERSION 1
#define BI_MAGIC	0		/* indices of longs */
#define BI_VERSION	1
#define BI_MEMSIZE	2		/* usable RAM from address 0 */
#define BI_CPUHZ	3
#define BI_HOWTO	4
#define BI_FRAMEBUFFER	5
#define BI_LONGS	6

#if defined(_KERNEL) && !defined(_LOCORE)
#define REG2(base, off)	(*(volatile u_int16_t *)((base) + (off)))
#define REG4(base, off)	(*(volatile u_int32_t *)((base) + (off)))
extern u_int32_t bootinfo[BI_LONGS];
#define cpu_hz		(bootinfo[BI_CPUHZ])
void	fb_init(void);
void	fb_output(const u_char *, int);
#endif

#endif /* _NANO68K_NANOREG_H_ */
