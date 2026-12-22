#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/syscall.h>
#include <unistd.h>
#include <linux/types.h>
#include <bpf/libbpf.h>
#include "roccet.skel.h"
#include "roccet_probe.skel.h"

#define PIN_PATH "/sys/fs/bpf/s25tweaks_roccet"
#define RKP_MARKER "/proc/uh_log"
#define PMD_SHIFT 21
#define PAGE_MASK 0xfffULL
#define MAX_ATTEMPTS 64
#define MAX_PROGS 16

static int libbpf_print_cb(enum libbpf_print_level level, const char *fmt, va_list args)
{
	if (level == LIBBPF_DEBUG)
		return 0;
	return vfprintf(stderr, fmt, args);
}

static uint64_t current_pid_tgid(void)
{
	uint32_t pid = (uint32_t)getpid();
	uint32_t tid = (uint32_t)syscall(SYS_gettid);

	return ((uint64_t)pid << 32) | tid;
}

static int is_colocated(__u64 image_va, const volatile __u64 *progs, __u32 count)
{
	__u64 image_pmd;
	__u32 i;

	if (!image_va || (image_va & PAGE_MASK) != 0)
		return 0;

	image_pmd = image_va >> PMD_SHIFT;
	if (count > MAX_PROGS)
		count = MAX_PROGS;

	for (i = 0; i < count; i++) {
		__u64 va = progs[i];

		if (va && (va >> PMD_SHIFT) == image_pmd)
			return 1;
	}
	return 0;
}

static struct roccet_bpf *load_colocated(int rkp)
{
	struct roccet_probe_bpf *probe = NULL;
	struct bpf_link *l_enter = NULL;
	struct bpf_link *l_exit = NULL;
	struct bpf_link *l_alloc = NULL;
	struct bpf_link *l_jit = NULL;
	struct roccet_bpf *bad[MAX_ATTEMPTS];
	struct roccet_bpf *good = NULL;
	int nbad = 0;
	int attempt;
	int i;

	probe = roccet_probe_bpf__open_and_load();
	if (!probe) {
		if (!rkp)
			return roccet_bpf__open_and_load();
		fprintf(stderr, "roccetctl: RKP probe load failed: %s\n", strerror(errno));
		return NULL;
	}

	probe->bss->target_pid_tgid = current_pid_tgid();

	l_enter = bpf_program__attach_kprobe(probe->progs.enter_st_alloc, false, "bpf_struct_ops_map_alloc");
	l_exit = bpf_program__attach_kprobe(probe->progs.exit_st_alloc, true, "bpf_struct_ops_map_alloc");
	l_alloc = bpf_program__attach_kprobe(probe->progs.trace_bpf_jit_alloc_exec, true, "bpf_jit_alloc_exec");
	l_jit = bpf_program__attach_kprobe(probe->progs.trace_bpf_int_jit_compile, true, "bpf_int_jit_compile");

	if (libbpf_get_error(l_enter) || libbpf_get_error(l_exit) ||
	    libbpf_get_error(l_alloc) || libbpf_get_error(l_jit)) {
		if (!libbpf_get_error(l_jit))
			bpf_link__destroy(l_jit);
		if (!libbpf_get_error(l_alloc))
			bpf_link__destroy(l_alloc);
		if (!libbpf_get_error(l_exit))
			bpf_link__destroy(l_exit);
		if (!libbpf_get_error(l_enter))
			bpf_link__destroy(l_enter);
		roccet_probe_bpf__destroy(probe);
		if (!rkp)
			return roccet_bpf__open_and_load();
		fprintf(stderr, "roccetctl: RKP kprobe attach failed\n");
		return NULL;
	}

	for (attempt = 0; attempt < MAX_ATTEMPTS; attempt++) {
		struct roccet_bpf *skel;

		probe->bss->in_st_alloc = 0;
		probe->bss->image_va = 0;
		probe->bss->prog_count = 0;

		skel = roccet_bpf__open_and_load();
		if (!skel) {
			fprintf(stderr, "roccetctl: open_and_load failed: %s\n", strerror(errno));
			break;
		}

		if (is_colocated(probe->bss->image_va, probe->bss->prog_addrs, probe->bss->prog_count)) {
			good = skel;
			break;
		}

		bad[nbad++] = skel;
	}

	bpf_link__destroy(l_jit);
	bpf_link__destroy(l_alloc);
	bpf_link__destroy(l_exit);
	bpf_link__destroy(l_enter);
	roccet_probe_bpf__destroy(probe);

	for (i = 0; i < nbad; i++)
		roccet_bpf__destroy(bad[i]);

	if (!good)
		fprintf(stderr, "roccetctl: failed to co-locate struct_ops trampoline with roccet BPF prog after %d attempts\n",
			nbad);

	return good;
}

static int cmd_load(void)
{
	struct roccet_bpf *skel;
	struct bpf_link *link;
	int rkp;
	int err;

	if (access(PIN_PATH, F_OK) == 0)
		return 0;

	libbpf_set_print(libbpf_print_cb);

	rkp = access(RKP_MARKER, F_OK) == 0;
	skel = load_colocated(rkp);
	if (!skel)
		return 1;

	link = bpf_map__attach_struct_ops(skel->maps.roccet);
	err = libbpf_get_error(link);
	if (err) {
		fprintf(stderr, "roccetctl: attach_struct_ops failed: %s\n", strerror(-err));
		roccet_bpf__destroy(skel);
		return 1;
	}

	err = bpf_link__pin(link, PIN_PATH);
	if (err) {
		fprintf(stderr, "roccetctl: pin %s failed: %s\n", PIN_PATH, strerror(-err));
		bpf_link__destroy(link);
		roccet_bpf__destroy(skel);
		return 1;
	}

	bpf_link__disconnect(link);
	bpf_link__destroy(link);
	roccet_bpf__destroy(skel);
	return 0;
}

static int cmd_unload(void)
{
	if (unlink(PIN_PATH) < 0 && errno != ENOENT) {
		fprintf(stderr, "roccetctl: unlink %s failed: %s\n", PIN_PATH, strerror(errno));
		return 1;
	}
	return 0;
}

static int cmd_status(void)
{
	return access(PIN_PATH, F_OK) == 0 ? 0 : 1;
}

int main(int argc, char **argv)
{
	if (argc != 2) {
		fprintf(stderr, "usage: %s <load|unload|status>\n", argv[0]);
		return 2;
	}
	if (strcmp(argv[1], "load") == 0)
		return cmd_load();
	if (strcmp(argv[1], "unload") == 0)
		return cmd_unload();
	if (strcmp(argv[1], "status") == 0)
		return cmd_status();
	fprintf(stderr, "unknown command: %s\n", argv[1]);
	return 2;
}
