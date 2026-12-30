/* Count instructions and memory accesses; print them when QEMU exits. */
#include <stdio.h>
#include "qemu-plugin.h"
QEMU_PLUGIN_EXPORT int qemu_plugin_version = QEMU_PLUGIN_VERSION;
static qemu_plugin_u64 insns, reads, writes;
static struct qemu_plugin_scoreboard *sb;
struct c { uint64_t i, r, w; };
static void on_tb(qemu_plugin_id_t id, struct qemu_plugin_tb *tb) {
  size_t n = qemu_plugin_tb_n_insns(tb);
  for (size_t k = 0; k < n; k++) {
    struct qemu_plugin_insn *x = qemu_plugin_tb_get_insn(tb, k);
    qemu_plugin_register_vcpu_insn_exec_inline_per_vcpu(x, QEMU_PLUGIN_INLINE_ADD_U64, insns, 1);
    qemu_plugin_register_vcpu_mem_inline_per_vcpu(x, QEMU_PLUGIN_MEM_R, QEMU_PLUGIN_INLINE_ADD_U64, reads, 1);
    qemu_plugin_register_vcpu_mem_inline_per_vcpu(x, QEMU_PLUGIN_MEM_W, QEMU_PLUGIN_INLINE_ADD_U64, writes, 1);
  }
}
static void done(qemu_plugin_id_t id, void *p) {
  fprintf(stderr, "\n@@ icount insns=%llu reads=%llu writes=%llu\n", (unsigned long long)qemu_plugin_u64_sum(insns),
    (unsigned long long)qemu_plugin_u64_sum(reads), (unsigned long long)qemu_plugin_u64_sum(writes));
}
QEMU_PLUGIN_EXPORT int qemu_plugin_install(qemu_plugin_id_t id, const qemu_info_t *info, int argc, char **argv) {
  sb = qemu_plugin_scoreboard_new(sizeof(struct c));
  insns = qemu_plugin_scoreboard_u64_in_struct(sb, struct c, i);
  reads = qemu_plugin_scoreboard_u64_in_struct(sb, struct c, r);
  writes = qemu_plugin_scoreboard_u64_in_struct(sb, struct c, w);
  qemu_plugin_register_vcpu_tb_trans_cb(id, on_tb);
  qemu_plugin_register_atexit_cb(id, done, NULL);
  return 0;
}
