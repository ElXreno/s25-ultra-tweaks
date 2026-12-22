#include <linux/bpf.h>
#include <linux/types.h>
#include <bpf/bpf_helpers.h>
#include <bpf/bpf_core_read.h>

char _license[] SEC("license") = "GPL";

#define MAX_PROGS 16

struct arm64_pt_regs {
	__u64 regs[31];
	__u64 sp;
	__u64 pc;
	__u64 pstate;
};

struct bpf_prog_aux {
	char name[BPF_OBJ_NAME_LEN];
} __attribute__((preserve_access_index));

struct bpf_prog {
	enum bpf_prog_type type;
	unsigned int (*bpf_func)(const void *, const struct bpf_insn *);
	struct bpf_prog_aux *aux;
} __attribute__((preserve_access_index));

volatile __u64 target_pid_tgid = 0;
volatile __u32 in_st_alloc = 0;
volatile __u64 image_va = 0;
volatile __u32 prog_count = 0;
volatile __u64 prog_addrs[MAX_PROGS] = {};

SEC("kprobe/bpf_struct_ops_map_alloc")
int enter_st_alloc(struct arm64_pt_regs *ctx)
{
	(void)ctx;
	if (bpf_get_current_pid_tgid() == target_pid_tgid)
		in_st_alloc = 1;
	return 0;
}

SEC("kretprobe/bpf_struct_ops_map_alloc")
int exit_st_alloc(struct arm64_pt_regs *ctx)
{
	(void)ctx;
	if (bpf_get_current_pid_tgid() == target_pid_tgid)
		in_st_alloc = 0;
	return 0;
}

SEC("kretprobe/bpf_jit_alloc_exec")
int trace_bpf_jit_alloc_exec(struct arm64_pt_regs *ctx)
{
	__u64 ret;

	if (bpf_get_current_pid_tgid() != target_pid_tgid)
		return 0;
	if (!in_st_alloc)
		return 0;

	ret = ctx->regs[0];
	if (ret)
		image_va = ret;
	return 0;
}

SEC("kretprobe/bpf_int_jit_compile")
int trace_bpf_int_jit_compile(struct arm64_pt_regs *ctx)
{
	struct bpf_prog *prog;
	struct bpf_prog_aux *aux;
	char name[8] = {};
	__u64 func_va;
	__u32 idx;

	if (bpf_get_current_pid_tgid() != target_pid_tgid)
		return 0;

	prog = (struct bpf_prog *)ctx->regs[0];
	if (!prog)
		return 0;

	if (BPF_CORE_READ(prog, type) != BPF_PROG_TYPE_STRUCT_OPS)
		return 0;

	aux = BPF_CORE_READ(prog, aux);
	if (!aux)
		return 0;

	BPF_CORE_READ_INTO(&name, aux, name);
	if (name[0] != 'r' || name[1] != 'o' || name[2] != 'c' ||
	    name[3] != 'c' || name[4] != 'e' || name[5] != 't' ||
	    name[6] != '_')
		return 0;

	func_va = (__u64)BPF_CORE_READ(prog, bpf_func);
	if (!func_va)
		return 0;

	idx = prog_count;
	if (idx < MAX_PROGS) {
		prog_addrs[idx] = func_va;
		prog_count = idx + 1;
	}
	return 0;
}
