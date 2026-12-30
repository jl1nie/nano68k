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
	{ "clock",	TIMER_BASE,	5 },
	{ "nsio",	SIO_BASE,	6 },
	{ "ld",		SD_BASE,	2 },
	{ "fb",		VIDEO_BASE,	0 },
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

	printf(": interface version %d\n", REG2(SYS_BASE, SYS_VERSION));
	for (i = 0; i < sizeof(devs) / sizeof(devs[0]); i++)
		config_found(self, &devs[i], mainbus_print);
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
