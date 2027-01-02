/*
 * Registers and boot information of the nano68k system.
 * Specification: docs/system/nano.md; with NANO138 docs/system/m138k-devices.md
 */
#ifndef _NANO68K_NANOREG_H_
#define _NANO68K_NANOREG_H_

#if defined(_KERNEL_OPT)
#include "opt_nano138.h"
#endif

#ifdef NANO138
/* All registers take 32-bit accesses only. */
#define SYS_BASE	0xff009000	/* control */
#define  SYS_COMMAND	0x04
#define   SYS_RESTART	1
#define  SYS_ID		0x10
#define   SYS_ID_138K	0x4e383438
#define  SYS_VERSION	0x14
#define  SYS_CLOCK	0x18
#define  SYS_RAM	0x1c
#define  SYS_PROGRESS	0x20

#define INTC_BASE(l)	(0xff000000 + 0x1000 * ((l) - 1))	/* one per level */
#define  INTC_ENABLE	0x10

#define TIMER_BASE	0xff006000	/* 64-bit nanoseconds; low half first */
#define  TIMER_LOW	0x00
#define  TIMER_HIGH	0x04		/*  as it was when the low half was read */
#define  TIMER_ALARM	0x08		/*  low half starts the alarm */
#define  TIMER_ALARMH	0x0c
#define  TIMER_ENABLE	0x10
#define  TIMER_CLEAR	0x1c

#define SIO_BASE	0xff020000
#define  SIO_DATA	0x00
#define  SIO_STATUS	0x04
#define  SIO_ENABLE	0x08
#define  SIO_DIVISOR	0x0c

#define SD_BASE		0xff021000
#define  SD_CTRL	0x00
#define   SD_WIDE	0x0001
#define   SD_INTR	0x0002
#define   SD_CLOCKON	0x0004
#define   SD_CLOCK(n)	((n) << 8)	/*   CPU clock / (2(n+1)) */
#define  SD_ARG		0x04
#define  SD_CMD		0x08
#define   SD_RESP	0x0040
#define   SD_LONG	0x0080
#define   SD_CRC	0x0100
#define   SD_INDEX	0x0200
#define   SD_WAIT	0x0400		/*   while the card is busy */
#define   SD_DATA	0x0800
#define   SD_FROMCARD	0x1000
#define  SD_STATUS	0x0c
#define   SD_BUSY	0x01
#define   SD_DONE	0x02		/*   write 1 to clear */
#define   SD_NORESP	0x04
#define   SD_ERRORS	0x7c
#define  SD_RESPONSE(i)	(0x10 + 4 * (i))
#define  SD_BLOCKS	0x20		/*  length << 16 | count */
#define  SD_LIMIT	0x24		/*  timeout in SD clocks */
#define  SD_ABORT	0x2c
#define  SD_SEGADDR(i)	(0x100 + 8 * (i))
#define  SD_SEGLEN(i)	(0x104 + 8 * (i))
#define VIDEO_BASE	0xff022000
#define  VIDEO_CTRL	0x04
#define   VIDEO_ON	0x0001
#define   VIDEO_2BIT	0x0002
#define  VIDEO_START	0x08		/*  bytes, a multiple of 128 */
#define  VIDEO_PALETTE	0x0c
#define  VIDEO_STATUS	0x10
#define   VIDEO_BLIT	0x0004		/*   BitBLT is built in */
#define   VIDEO_BLITBUSY 0x0008
#define   VIDEO_CANTURN	0x0020		/*   the circuit knows portrait */
#define   VIDEO_TURN(t)	((t) << 2)	/*  in VIDEO_CTRL: 0 landscape, 1, 2 */

#define INPUT_BASE	0xff023000	/* keyboard and mouse: docs/system/input138.md */
#define  INPUT_IDVALUE	0x4e384849
#define INPUT_LEVEL	2

#define FB_PHYS		0xff800000	/* the top of RAM again, never cached */
#define FB_MEMORY	FB_PHYS		/* seen through TT1 */
#define FB_SIZE		0x80000		/* taken from the top of RAM */
#else /* !NANO138 */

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
#define  SIO_ENABLE	0x04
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
#define   VIDEO_TURN(t)	((t) << 3)	/*   0 landscape, 1, 2 */
#define  VIDEO_START	0x02		/*  address / 128 */
#define  VIDEO_STATUS	0x04
#define   VIDEO_CANTURN	0x0002		/*   the circuit knows portrait */
#define  VIDEO_BLITSTAT	0x12		/* docs/video/blit20.md */
#define   VIDEO_BLIT	0x0004		/*   BitBLT is built in */
#define   VIDEO_BLITBUSY 0x0008

#define INPUT_BASE	0x40050000	/* keyboard and mouse: docs/system/input138.md */
#define  INPUT_IDVALUE	0x4e324849	/*  32-bit registers, as two words here */
#define INPUT_LEVEL	4

#define FB_WINDOW	0x44000000	/* the RAM again, seen through TT0 */
#define FB_SIZE		0x40000		/* taken from the top of RAM */
#define FB_PHYS		(bootinfo[BI_MEMSIZE] - FB_SIZE)
#define FB_MEMORY	(FB_WINDOW + FB_PHYS)
#endif /* NANO138 */

/* Keyboard and mouse, the same offsets in both */
#define  INPUT_ID	0x00
#define  INPUT_STATUS	0x04
#define   INPUT_WAITING	0x0001
#define   INPUT_LOST	0x0002		/*   write 1 to clear */
#define  INPUT_INTEN	0x08
#define  INPUT_HEAD	0x0c
#define  INPUT_DATA	0x10
#define  INPUT_POP	0x14

/* Bits of the serial port, the same in both */
#define   SIO_RXRDY	0x0001
#define   SIO_TXROOM	0x0002
#define   SIO_TXIDLE	0x0004
#define   SIO_OVERRUN	0x0008		/*   write 1 to clear */
#define   SIO_FRAMING	0x0010		/*   write 1 to clear */
#define   SIO_RXINT	0x0001
#define   SIO_TXINT	0x0002		/*   send FIFO at most half full */

/* Left by the Nano's boot ROM; address in %a0, magic in %d0. On the 138K locore fills in two. */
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
extern int keyboard_layout;		/* machdep.keyboard: 0 US, 1 Japanese */
void	nsiotype(const u_char *, int);	/* input for the console */
void	input_soft(void);
#endif

#endif /* _NANO68K_NANOREG_H_ */
