/*
 * Fixed devices of the nano68k system.
 */
#include <sys/param.h>
#include <sys/systm.h>
#include <sys/device.h>

#include <machine/cpu.h>
#include <machine/autoconf.h>
#include <machine/nanoreg.h>

static struct mainbus_attach_args devs[] = {
#ifdef NANO138
	{ "clock",	TIMER_BASE,	6 },
	{ "nsio",	SIO_BASE,	5 },
	{ "ld",		SD_BASE,	3 },
	{ "fb",		VIDEO_BASE,	0 },
	{ "input",	INPUT_BASE,	INPUT_LEVEL },
#else
	{ "clock",	TIMER_BASE,	5 },
	{ "nsio",	SIO_BASE,	6 },
	{ "ld",		SD_BASE,	2 },
	{ "fb",		VIDEO_BASE,	0 },
	{ "input",	INPUT_BASE,	INPUT_LEVEL },
#endif
};

static int	mainbus_match(struct device *, struct cfdata *, void *);
static void	mainbus_attach(struct device *, struct device *, void *);
static int	mainbus_print(void *, const char *);

const struct cfattach mainbus_ca = {
	sizeof(struct device), mainbus_match, mainbus_attach
};

static int
mainbus_match(struct device *parent, struct cfdata *cf, void *aux)
{

	return (cf->cf_unit == 0);
}

static void
mainbus_attach(struct device *parent, struct device *self, void *aux)
{
	int i;

#ifdef NANO138
	printf(": interface version %d\n", REG4(SYS_BASE, SYS_VERSION));
	/* Every device with an interrupt is input 0 of the controller for its level. */
	for (i = 0; i < sizeof(devs) / sizeof(devs[0]); i++)
		if (config_found(self, &devs[i], mainbus_print) != NULL &&
		    devs[i].ma_ilvl != 0)
			REG4(INTC_BASE(devs[i].ma_ilvl), INTC_ENABLE) = 1;
#else
	printf(": interface version %d\n", REG2(SYS_BASE, SYS_VERSION));
	for (i = 0; i < sizeof(devs) / sizeof(devs[0]); i++)
		config_found(self, &devs[i], mainbus_print);
#endif
}

static int
mainbus_print(void *aux, const char *pnp)
{
	struct mainbus_attach_args *ma = aux;

	if (pnp)
		printf("%s at %s", ma->ma_name, pnp);
	printf(" addr 0x%lx ipl %d", (u_long)ma->ma_addr, ma->ma_ilvl);
	return (UNCONF);
}
