#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <bpf/libbpf.h>
#include "roccet.skel.h"

#define PIN_PATH "/sys/fs/bpf/s25tweaks_roccet"

static int libbpf_print_cb(enum libbpf_print_level level, const char *fmt, va_list args)
{
	if (level == LIBBPF_DEBUG)
		return 0;
	return vfprintf(stderr, fmt, args);
}

static int cmd_load(void)
{
	struct roccet_bpf *skel;
	struct bpf_link *link;
	int err;

	if (access(PIN_PATH, F_OK) == 0)
		return 0;

	libbpf_set_print(libbpf_print_cb);

	skel = roccet_bpf__open_and_load();
	if (!skel) {
		fprintf(stderr, "roccetctl: open_and_load failed: %s\n", strerror(errno));
		return 1;
	}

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
