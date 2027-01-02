/*
 * Clock of the nano68k system: periodic interrupt and free-running cycle count.
 * On the 138K the count is in nanoseconds and each tick sets the alarm for the next.
 * There is no battery clock.
 */
#include <sys/param.h>
#include <sys/systm.h>
#include <sys/device.h>
#include <sys/kernel.h>

#include <machine/cpu.h>
#include <machine/autoconf.h>
#include <machine/nanoreg.h>

static int	clock_match(struct device *, struct cfdata *, void *);
static void	clock_attach(struct device *, struct device *, void *);
void		clockintr(struct clockframe *);

const struct cfattach clock_ca = {
	sizeof(struct device), clock_match, clock_attach
};

static u_int32_t period;		/* cycles per tick */
static u_int32_t lasttick;		/* cycle count of the last tick */

#ifdef NANO138
static u_int64_t alarm;			/* the last tick again, all 64 bits */

#define cycles()	REG4(TIMER_BASE, TIMER_LOW)
#define count_hz	1000000000
#define count_us(n)	((n) / 1000)
#define us_count(us)	((us) * 1000)

static void
setalarm(void)
{
	u_int64_t next = alarm + period;

	REG4(TIMER_BASE, TIMER_ALARMH) = next >> 32;
	REG4(TIMER_BASE, TIMER_ALARM) = next;	/* fires at once if past */
}
#else
#define cycles()	REG4(TIMER_BASE, TIMER_COUNT)
#define count_hz	cpu_hz
#define count_us(n)	((n) * 1000 / (cpu_hz / 1000))
#define us_count(us)	((us) * (cpu_hz / 100000) / 10)
#endif

static int
clock_match(struct device *parent, struct cfdata *cf, void *aux)
{
	struct mainbus_attach_args *ma = aux;

	return (strcmp(ma->ma_name, "clock") == 0);
}

static void
clock_attach(struct device *parent, struct device *self, void *aux)
{

	printf(": %d ticks per second, no battery clock\n", hz);
}

void
cpu_initclocks()
{
	int s;

	tick = 1000000 / hz;
	tickfix = 1000000 - hz * tick;
	if (tickfix)
		panic("cpu_initclocks: hz %d", hz);
	period = count_hz / hz;

	s = splhigh();
#ifdef NANO138
	lasttick = cycles();
	alarm = (u_int64_t)REG4(TIMER_BASE, TIMER_HIGH) << 32 | lasttick;
	REG4(TIMER_BASE, TIMER_CLEAR) = 1;
	REG4(TIMER_BASE, TIMER_ENABLE) = 1;
	setalarm();
#else
	REG4(TIMER_BASE, TIMER_PERIOD) = period;
	lasttick = cycles();
	REG2(TIMER_BASE, TIMER_STATUS) = TIMER_TICK | TIMER_MISSED;
	REG2(TIMER_BASE, TIMER_ENABLE) = 1;
#endif
	splx(s);
}

/*
 * Called from locore at the timer's level. The timer keeps its rhythm however late we are, and the
 * cycle count tells how many ticks have passed.
 */
void
clockintr(struct clockframe *frame)
{

#ifdef NANO138
	REG4(TIMER_BASE, TIMER_CLEAR) = 1;
#else
	REG2(TIMER_BASE, TIMER_STATUS) = TIMER_TICK | TIMER_MISSED;
#endif
	while (cycles() - lasttick >= period) {
		lasttick += period;
#ifdef NANO138
		alarm += period;
#endif
		hardclock(frame);
	}
#ifdef NANO138
	setalarm();
#endif
}

void
setstatclockrate(int newhz)
{

	/* Statistics use hardclock. */
}

void
microtime(struct timeval *tvp)
{
	static struct timeval last;
	u_int32_t n;
	int s;

	s = splhigh();
	*tvp = time;
	n = period ? cycles() - lasttick : 0;
	if (n > 8 * period)			/* keep the product in 32 bits */
		n = 8 * period;
	tvp->tv_usec += count_us(n);
	while (tvp->tv_usec >= 1000000) {
		tvp->tv_sec++;
		tvp->tv_usec -= 1000000;
	}
	/* Never return the same time twice. */
	if (tvp->tv_sec == last.tv_sec && tvp->tv_usec <= last.tv_usec &&
	    (tvp->tv_usec = last.tv_usec + 1) >= 1000000) {
		tvp->tv_sec++;
		tvp->tv_usec -= 1000000;
	}
	last = *tvp;
	splx(s);
}

/*
 * The argument of delay() times 256, as the macro in param.h passes it.
 */
void
_delay(unsigned usec256)
{
	u_int32_t start, n;

	start = cycles();
	n = us_count(usec256 >> 8) + 1;
	while (cycles() - start < n)
		;
}

void
inittodr(time_t base)
{

	time.tv_sec = base;
	time.tv_usec = 0;
	if (base < 5 * 365 * 86400)
		printf("WARNING: no usable time in the file system -- "
		    "CHECK AND RESET THE DATE!\n");
}

void
resettodr()
{

	/* The superblock keeps the time. */
}
