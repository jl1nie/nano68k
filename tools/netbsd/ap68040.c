/* QEMU plugin: events that cost time on the AP68040. SIGRTMIN+3 prints the counters so far.
 * Models: two 4 KiB (option kib=8, 16 ... each), 4-way, 16-byte-line caches (data cache copyback, no-allocate for devices) and two 64-entry, 4-way
 * translation caches. PFLUSHA empties the latter. Flushes of single pages and lines are not modelled. */
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <glib.h>
#include "qemu-plugin.h"
QEMU_PLUGIN_EXPORT int qemu_plugin_version = QEMU_PLUGIN_VERSION;
static struct { uint64_t insn, block, read, write, imiss, dmiss, back, iatc, datc, io, l2miss, l2back; } n;
struct set { uint64_t tag[4]; uint8_t dirty[4], next; };
static unsigned mask = 63;
static unsigned mask2;                       /* option l2=KIB: a unified 4-way second cache, copyback */
static int wide = 1;                         /* option line=N: its lines have N bytes, each 16 valid and dirty on their own */
static struct big { uint64_t tag[4]; uint8_t valid[4], dirty[4], next; } l2[16384];
static struct set ic[1024], dc[1024], ia[16], da[16];

static uint64_t victim;                      /* tag of the dirty line the last miss pushed out, or 0 */
static int look(struct set *s, uint64_t tag, int write, uint64_t *back) {
  victim = 0;
  for (int i = 0; i < 4; i++) if (s->tag[i] == tag) { s->dirty[i] |= write; return 1; }
  int v = s->next++ & 3;
  if (back && s->dirty[v]) { ++*back; victim = s->tag[v]; }
  s->tag[v] = tag; s->dirty[v] = write;
  return 0;
}
static void second(uint64_t part, int write) {   /* a read fetches the whole line, a pushed line needs no fetch */
  if (!mask2) return;
  uint64_t line = part / wide; struct big *s = &l2[line & mask2]; int bit = 1 << part % wide, i;
  for (i = 0; i < 4 && !(s->valid[i] && s->tag[i] == line); i++);
  if (i == 4) { i = s->next++ & 3; if (s->dirty[i]) n.l2back++; s->tag[i] = line; s->valid[i] = s->dirty[i] = 0; }
  if (write) { s->valid[i] |= bit; s->dirty[i] |= bit; }
  else if (!(s->valid[i] & bit)) { n.l2miss++; s->valid[i] = (1 << wide) - 1; }
}
static void block(unsigned c, void *u) { n.block++; n.insn += (uintptr_t)u; }
struct line { uint64_t host, page, phys; };
static void fetch(unsigned c, void *u) {
  struct line *l = u;
  if (!look(&ia[l->page & 15], l->page + 1, 0, NULL)) n.iatc++;
  if (!look(&ic[l->host & mask], l->host + 1, 0, NULL)) { n.imiss++; second(l->phys, 0); }
}
static void flush(unsigned c, void *u) { memset(ia, 0, sizeof ia); memset(da, 0, sizeof da); }
static void data(unsigned c, qemu_plugin_meminfo_t m, uint64_t va, void *u) {
  int w = qemu_plugin_mem_is_store(m), size = 1 << qemu_plugin_mem_size_shift(m);
  if (w) n.write++; else n.read++;
  struct qemu_plugin_hwaddr *h = qemu_plugin_get_hwaddr(m, va);
  if (!h || qemu_plugin_hwaddr_is_io(h)) { n.io++; return; }
  uint64_t pa = qemu_plugin_hwaddr_phys_addr(h), page = va >> 12;
  if (!look(&da[page & 15], page + 1, 0, NULL)) n.datc++;
  for (uint64_t l = pa >> 4; l <= (pa + size - 1) >> 4; l++) if (!look(&dc[l & mask], l + 1, w, &n.back)) {
    uint64_t v = victim; n.dmiss++; second(l, 0); if (v) second(v - 1, 1);
  }
}
static void on_tb(qemu_plugin_id_t id, struct qemu_plugin_tb *tb) {
  size_t k = qemu_plugin_tb_n_insns(tb); uint64_t last = 0;
  qemu_plugin_register_vcpu_tb_exec_cb(tb, block, QEMU_PLUGIN_CB_NO_REGS, (void *)k);
  for (size_t i = 0; i < k; i++) {
    struct qemu_plugin_insn *x = qemu_plugin_tb_get_insn(tb, i);
    uint64_t h = (uint64_t)qemu_plugin_insn_haddr(x) >> 4; uint8_t op[2];
    if (h != last) {
      static uint64_t base;                                  /* the first code runs untranslated: gives the address of RAM */
      if (!base) base = h - (qemu_plugin_insn_vaddr(x) >> 4);
      struct line *l = g_new(struct line, 1); l->host = last = h; l->phys = h - base; l->page = qemu_plugin_insn_vaddr(x) >> 12;
      qemu_plugin_register_vcpu_insn_exec_cb(x, fetch, QEMU_PLUGIN_CB_NO_REGS, l);
    }
    if (qemu_plugin_insn_data(x, op, 2) == 2 && op[0] == 0xF5 && (op[1] == 0x10 || op[1] == 0x18))
      qemu_plugin_register_vcpu_insn_exec_cb(x, flush, QEMU_PLUGIN_CB_NO_REGS, NULL);
    qemu_plugin_register_vcpu_mem_cb(x, data, QEMU_PLUGIN_CB_NO_REGS, QEMU_PLUGIN_MEM_RW, NULL);
  }
}
static void show(int sig) {
  char b[400]; int l = snprintf(b, sizeof b, "\n@@ events insn=%lu block=%lu read=%lu write=%lu imiss=%lu dmiss=%lu back=%lu iatc=%lu datc=%lu io=%lu l2miss=%lu l2back=%lu\n",
    n.insn, n.block, n.read, n.write, n.imiss, n.dmiss, n.back, n.iatc, n.datc, n.io, n.l2miss, n.l2back);
  if (write(2, b, l) < 0) return;
}
static void done(qemu_plugin_id_t id, void *p) { show(0); }
QEMU_PLUGIN_EXPORT int qemu_plugin_install(qemu_plugin_id_t id, const qemu_info_t *info, int argc, char **argv) {
  for (int i = 0; i < argc; i++) if (!strncmp(argv[i], "kib=", 4)) mask = atoi(argv[i] + 4) * 16 - 1;
    else if (!strncmp(argv[i], "l2=", 3)) mask2 = atoi(argv[i] + 3) * 16;
    else if (!strncmp(argv[i], "line=", 5)) wide = atoi(argv[i] + 5) / 16;
  if (mask2) mask2 = mask2 / wide - 1;
  signal(SIGRTMIN + 3, show);
  qemu_plugin_register_vcpu_tb_trans_cb(id, on_tb);
  qemu_plugin_register_atexit_cb(id, done, NULL);
  return 0;
}
