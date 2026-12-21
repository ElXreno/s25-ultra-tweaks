#include <stdbool.h>
#include <linux/bpf.h>
#include <linux/types.h>
#include <bpf/bpf_helpers.h>
#include <bpf/bpf_core_read.h>
#include <bpf/bpf_tracing.h>

char _license[] SEC("license") = "GPL";

#define BPF_STRUCT_OPS(name, args...) \
	SEC("struct_ops/" #name) \
	BPF_PROG(name, args)

#define TCP_CA_NAME_MAX 16
#define TCP_INIT_CWND 10U
#define U32_MAX 0xFFFFFFFFU
#define U16_MAX 0xFFFFU

#define USEC_PER_MSEC 1000UL
#define USEC_PER_SEC 1000000UL

#define BICTCP_BETA_SCALE 1024U
#define BICTCP_HZ 10

#define ROCCET_ALPHA_TIMES_100 20U
#define ROCCET_NEXT_MIN_RTT_PROBE_MS 5000U
#define ROCCET_MAX_PROBE_INTERVAL_MS 10000U
#define ROCCET_MAX_SRRTT_CHECK_INTERVAL_MS 1000U

#define ROCCET_F_INIT_LIMIT (1U << 0)
#define ROCCET_F_INIT_LAUNCH (1U << 1)
#define ROCCET_F_LAST_EV_SET (1U << 2)
#define ROCCET_F_PROBE_TIMERS (1U << 3)

#define min(a, b) ((a) < (b) ? (a) : (b))
#define max(a, b) ((a) > (b) ? (a) : (b))

extern unsigned long CONFIG_HZ __kconfig;

#define HZ ((__u32)CONFIG_HZ)
#define USEC_PER_JIFFY (USEC_PER_SEC / CONFIG_HZ)
#define tcp_jiffies32 ((__u32)bpf_jiffies64())

static __always_inline __u32 now_us32(void)
{
	return (__u32)(bpf_jiffies64() * USEC_PER_JIFFY);
}

static __always_inline bool before(__u32 seq1, __u32 seq2)
{
	return (__s32)(seq1 - seq2) < 0;
}

#define after(seq2, seq1) before(seq1, seq2)

static __always_inline bool time_between32(__u32 a, __u32 b, __u32 c)
{
	return (__u32)(a - b) <= (__u32)(c - b);
}

enum sk_pacing {
	SK_PACING_NONE = 0,
	SK_PACING_NEEDED = 1,
	SK_PACING_FQ = 2,
};

enum tcp_ca_state {
	TCP_CA_Open = 0,
	TCP_CA_Disorder = 1,
	TCP_CA_CWR = 2,
	TCP_CA_Recovery = 3,
	TCP_CA_Loss = 4,
};

enum tcp_ca_event {
	CA_EVENT_TX_START = 0,
	CA_EVENT_CWND_RESTART = 1,
	CA_EVENT_COMPLETE_CWR = 2,
	CA_EVENT_LOSS = 3,
	CA_EVENT_ECN_NO_CE = 4,
	CA_EVENT_ECN_IS_CE = 5,
};

struct netns_ipv4 {
	__u8 sysctl_tcp_slow_start_after_idle;
	int sysctl_tcp_pacing_ss_ratio;
} __attribute__((preserve_access_index));

struct net {
	struct netns_ipv4 ipv4;
} __attribute__((preserve_access_index));

typedef struct {
	struct net *net;
} __attribute__((preserve_access_index)) possible_net_t;

struct sock_common {
	possible_net_t skc_net;
} __attribute__((preserve_access_index));

struct sock {
	struct sock_common __sk_common;
	unsigned long sk_pacing_rate;
	unsigned long sk_max_pacing_rate;
	__u32 sk_pacing_status;
} __attribute__((preserve_access_index));

struct inet_sock {
	struct sock sk;
} __attribute__((preserve_access_index));

struct inet_connection_sock {
	struct inet_sock icsk_inet;
	__u32 icsk_rto;
	__u8 icsk_ca_state:5;
	__u64 icsk_ca_priv[13];
} __attribute__((preserve_access_index));

struct tcp_sock {
	struct inet_connection_sock inet_conn;
	__u32 snd_nxt;
	__u32 snd_una;
	__u32 lsndtime;
	__u32 mss_cache;
	__u32 srtt_us;
	__u32 packets_out;
	__u32 max_packets_out;
	__u32 snd_cwnd;
	__u32 snd_cwnd_cnt;
	__u32 snd_cwnd_clamp;
	__u32 snd_ssthresh;
	__u8 is_cwnd_limited:1;
} __attribute__((preserve_access_index));

struct ack_sample {
	__u32 pkts_acked;
	__s32 rtt_us;
	__u32 in_flight;
} __attribute__((preserve_access_index));

struct rate_sample {
	__u64 prior_mstamp;
	__u32 prior_delivered;
	__s32 delivered;
	long interval_us;
	__u32 snd_interval_us;
	__u32 rcv_interval_us;
	long rtt_us;
	int losses;
	__u32 acked_sacked;
	__u32 prior_in_flight;
	bool is_app_limited;
	bool is_retrans;
	bool is_ack_delayed;
} __attribute__((preserve_access_index));

struct tcp_congestion_ops {
	__u32 (*ssthresh)(struct sock *sk);
	void (*cong_avoid)(struct sock *sk, __u32 ack, __u32 acked);
	void (*set_state)(struct sock *sk, __u8 new_state);
	void (*cwnd_event)(struct sock *sk, enum tcp_ca_event ev);
	void (*in_ack_event)(struct sock *sk, __u32 flags);
	void (*pkts_acked)(struct sock *sk, const struct ack_sample *sample);
	__u32 (*min_tso_segs)(struct sock *sk);
	void (*cong_control)(struct sock *sk, const struct rate_sample *rs);
	__u32 (*undo_cwnd)(struct sock *sk);
	__u32 (*sndbuf_expand)(struct sock *sk);
	char name[TCP_CA_NAME_MAX];
	void *owner;
	__u32 flags;
	void (*init)(struct sock *sk);
	void (*release)(struct sock *sk);
};

extern __u32 tcp_slow_start(struct tcp_sock *tp, __u32 acked) __ksym;
extern void tcp_cong_avoid_ai(struct tcp_sock *tp, __u32 w, __u32 acked) __ksym;
extern __u32 tcp_reno_undo_cwnd(struct sock *sk) __ksym;

static __always_inline struct inet_connection_sock *inet_csk(const struct sock *sk)
{
	return (struct inet_connection_sock *)sk;
}

static __always_inline void *inet_csk_ca(const struct sock *sk)
{
	return (void *)inet_csk(sk)->icsk_ca_priv;
}

static __always_inline struct tcp_sock *tcp_sk(const struct sock *sk)
{
	return (struct tcp_sock *)sk;
}

static __always_inline bool tcp_in_slow_start(const struct tcp_sock *tp)
{
	return tp->snd_cwnd < tp->snd_ssthresh;
}

static __always_inline bool tcp_is_cwnd_limited(const struct sock *sk)
{
	const struct tcp_sock *tp = tcp_sk(sk);

	if (tcp_in_slow_start(tp))
		return tp->snd_cwnd < 2 * tp->max_packets_out;

	return !!BPF_CORE_READ_BITFIELD(tp, is_cwnd_limited);
}

static __always_inline bool tcp_in_cwnd_reduction(const struct sock *sk)
{
	__u8 st = BPF_CORE_READ_BITFIELD(inet_csk(sk), icsk_ca_state);

	return st == TCP_CA_CWR || st == TCP_CA_Recovery;
}

enum roccet_state {
	LAUNCH = 0,
	ORBITER = 1,
	RTT_PROBE_ENTER = 2,
	RTT_PROBE = 3,
	RTT_PROBE_REFILL = 4,
	DRAIN = 5,
};

struct roccettcp {
	__u32 cnt;
	__u32 last_max_cwnd;
	__u32 last_cwnd;
	__u32 last_time;
	__u32 bic_origin_point;
	__u32 bic_K;
	__u32 delay_min;
	__u32 epoch_start;
	__u32 ack_cnt;
	__u32 tcp_cwnd;
	__u32 curr_rtt;
	__u32 roccet_last_event_time_us;
	__u32 curr_min_rtt;
	__u32 next_min_rtt_probe;
	__u32 probe_min_rtt_until;
	__u32 refill_until;
	__u32 cwnd_before_min_rtt_probe;
	__u32 curr_srrtt;
	__u32 next_srrtt_check_ts;
	__u32 last_rtt;
	__u32 interval_snd_seq_start;
	__u32 interval_una_seq_start;
	__u32 ack_carry_over;
	__u32 last_ack_rate_time;
	__u16 ack_rate_last_rate;
	__u16 curr_ack_rate;
	__u16 ack_rate_cnt;
	__u8 state;
	__u8 flags;
};

_Static_assert(sizeof(struct roccettcp) <= 104, "roccettcp exceeds icsk_ca_priv");

static const __u32 sr_rtt_upper_bound = 100;
static const __s32 ack_rate_diff_ss = 10;
static const int fast_convergence = 1;
static const __u32 beta = 717;
static const __u32 initial_ssthresh = 0;
static const int tcp_friendliness = 1;

static const __u32 cube_rtt_scale = 41 * 10;
static const __u32 beta_scale = 8 * (BICTCP_BETA_SCALE + 717) / 3 / (BICTCP_BETA_SCALE - 717);
static const __u64 cube_factor = (1ULL << (10 + 3 * BICTCP_HZ)) / (41 * 10);

static const __u8 cbrt_v[64] = {
	0,   54,  54,  54,  118, 118, 118, 118,
	123, 129, 134, 138, 143, 147, 151, 156,
	157, 161, 164, 168, 170, 173, 176, 179,
	181, 185, 187, 190, 192, 194, 197, 199,
	200, 202, 204, 206, 209, 211, 213, 215,
	217, 219, 221, 222, 224, 225, 227, 229,
	231, 232, 234, 236, 237, 239, 240, 242,
	244, 245, 246, 248, 250, 251, 252, 254,
};

static __always_inline int fls64(__u64 x)
{
	int num = 63;

	if (x == 0)
		return 0;
	if (!(x & (~0ULL << 32))) {
		num -= 32;
		x <<= 32;
	}
	if (!(x & (~0ULL << 48))) {
		num -= 16;
		x <<= 16;
	}
	if (!(x & (~0ULL << 56))) {
		num -= 8;
		x <<= 8;
	}
	if (!(x & (~0ULL << 60))) {
		num -= 4;
		x <<= 4;
	}
	if (!(x & (~0ULL << 62))) {
		num -= 2;
		x <<= 2;
	}
	if (!(x & (~0ULL << 63)))
		num -= 1;

	return num + 1;
}

static __always_inline __u32 cubic_root(__u64 a)
{
	__u32 x, b, shift;

	if (a < 64)
		return ((__u32)cbrt_v[(__u32)a] + 35) >> 6;

	b = fls64(a);
	b = ((b * 84) >> 8) - 1;
	shift = (__u32)(a >> (b * 3));

	if (shift >= 64)
		return 0;

	x = ((__u32)(((__u32)cbrt_v[shift] + 10) << b)) >> 6;
	if (x <= 1)
		return x;

	x = (2 * x + (__u32)(a / ((__u64)x * (__u64)(x - 1))));
	x = (x * 341) >> 10;
	return x;
}

static __always_inline void roccet_reset(struct sock *sk, struct roccettcp *ca)
{
	__u8 keep = ca->flags & (ROCCET_F_INIT_LIMIT | ROCCET_F_INIT_LAUNCH);
	__u32 now = now_us32();
	struct tcp_sock *tp = tcp_sk(sk);

	ca->cnt = 0;
	ca->last_max_cwnd = 0;
	ca->last_cwnd = 0;
	ca->last_time = 0;
	ca->bic_origin_point = 0;
	ca->bic_K = 0;
	ca->delay_min = 0;
	ca->epoch_start = 0;
	ca->ack_cnt = 0;
	ca->tcp_cwnd = 0;
	ca->curr_rtt = U32_MAX;
	ca->roccet_last_event_time_us = now;
	ca->curr_min_rtt = U32_MAX;
	ca->next_min_rtt_probe = 0;
	ca->probe_min_rtt_until = 0;
	ca->refill_until = 0;
	ca->cwnd_before_min_rtt_probe = 0;
	ca->curr_srrtt = 0;
	ca->next_srrtt_check_ts = 0;
	ca->last_rtt = U32_MAX;
	ca->interval_snd_seq_start = tp->snd_nxt;
	ca->interval_una_seq_start = tp->snd_una;
	ca->ack_carry_over = 0;
	ca->last_ack_rate_time = now;
	ca->ack_rate_last_rate = 0;
	ca->curr_ack_rate = 0;
	ca->ack_rate_cnt = 0;
	ca->state = LAUNCH;
	ca->flags = keep;
}

static __always_inline void roccet_set_next_srrtt_check_ts(struct roccettcp *ca, __u32 now)
{
	__u64 span = 5ULL * (__u64)ca->curr_rtt;
	__u64 cap = (__u64)ROCCET_MAX_SRRTT_CHECK_INTERVAL_MS * USEC_PER_MSEC;

	ca->next_srrtt_check_ts = now + (__u32)min(span, cap);
}

static __always_inline void roccet_set_next_min_rtt_probe_ts(struct roccettcp *ca)
{
	if (ca->state == RTT_PROBE || ca->state == RTT_PROBE_REFILL)
		return;

	ca->next_min_rtt_probe = now_us32() + ROCCET_NEXT_MIN_RTT_PROBE_MS * USEC_PER_MSEC;
}

static __always_inline void update_min_rtt(struct roccettcp *ca)
{
	if (ca->curr_rtt < ca->curr_min_rtt) {
		ca->curr_min_rtt = max(ca->curr_rtt, 1U);
		roccet_set_next_min_rtt_probe_ts(ca);
	}
}

static __always_inline __s32 get_ack_rate_diff(struct roccettcp *ca)
{
	if (ca->curr_ack_rate < ca->ack_rate_last_rate)
		return 0;
	return (__s32)(ca->curr_ack_rate - ca->ack_rate_last_rate);
}

static __always_inline void update_ack_rate(struct roccettcp *ca, __u32 acked, __u32 now)
{
	const __u32 idle_threshold = USEC_PER_SEC * 2;
	const __u32 interval = USEC_PER_MSEC * 100;
	bool interval_elapsed = !time_between32(now, ca->last_ack_rate_time - interval,
						ca->last_ack_rate_time + interval);

	if (interval_elapsed) {
		if (!time_between32(now, ca->last_ack_rate_time - idle_threshold,
				    ca->last_ack_rate_time + idle_threshold)) {
			ca->ack_rate_last_rate = 0;
			ca->curr_ack_rate = 0;
		} else {
			ca->ack_rate_last_rate = ca->curr_ack_rate;
			ca->curr_ack_rate = ca->ack_rate_cnt;
		}
		ca->ack_rate_cnt = (__u16)min(acked, (__u32)U16_MAX);
		ca->last_ack_rate_time = now;
	} else {
		__u32 sum = (__u32)ca->ack_rate_cnt + acked;

		ca->ack_rate_cnt = (__u16)min(sum, (__u32)U16_MAX);
	}
}

static __always_inline void update_srrtt(struct roccettcp *ca)
{
	__u64 rrtt;

	if (ca->curr_rtt < ca->curr_min_rtt) {
		ca->curr_rtt = max(ca->curr_rtt, 1U);
		ca->curr_min_rtt = ca->curr_rtt;
	}

	if (ca->curr_min_rtt == 0)
		return;

	rrtt = (100ULL * (__u64)(ca->curr_rtt - ca->curr_min_rtt)) / ca->curr_min_rtt;
	ca->curr_srrtt = (__u32)(((100ULL - ROCCET_ALPHA_TIMES_100) * (__u64)ca->curr_srrtt +
				  ROCCET_ALPHA_TIMES_100 * rrtt) / 100ULL);
}

static __always_inline void roccet_min_rtt_probe_ce(struct roccettcp *ca, __u32 cwnd)
{
	if (ca->state != RTT_PROBE)
		return;

	if (ca->cwnd_before_min_rtt_probe != 0)
		cwnd = ca->cwnd_before_min_rtt_probe;

	ca->cwnd_before_min_rtt_probe = max((__u32)(((__u64)cwnd * beta) / BICTCP_BETA_SCALE), 2U);
}

static __always_inline void roccet_congestion_event(struct sock *sk, __u32 now)
{
	struct tcp_sock *tp = tcp_sk(sk);
	struct roccettcp *ca = inet_csk_ca(sk);
	__u32 curr_cwnd = tp->snd_cwnd;

	ca->epoch_start = 0;
	ca->roccet_last_event_time_us = now;
	ca->flags |= ROCCET_F_LAST_EV_SET;

	if (ca->state == RTT_PROBE) {
		roccet_min_rtt_probe_ce(ca, curr_cwnd);
		return;
	}

	ca->cnt = 100 * curr_cwnd;

	if (ca->last_max_cwnd < curr_cwnd)
		ca->last_max_cwnd = curr_cwnd;

	tp->snd_cwnd = min(tp->snd_cwnd_clamp,
			   max((__u32)(((__u64)curr_cwnd * beta) / BICTCP_BETA_SCALE), 2U));
	tp->snd_ssthresh = tp->snd_cwnd;

	if (ca->state == LAUNCH)
		ca->state = ORBITER;
	else if (ca->state == ORBITER || ca->state == RTT_PROBE_REFILL)
		ca->state = DRAIN;
}

static __always_inline void roccet_enter_min_rtt_probe(struct sock *sk, __u32 now)
{
	struct tcp_sock *tp = tcp_sk(sk);
	struct roccettcp *ca = inet_csk_ca(sk);
	__u32 interval, probe_cwnd;

	if (ca->curr_rtt == U32_MAX) {
		ca->state = ORBITER;
		return;
	}

	ca->next_min_rtt_probe = tcp_jiffies32;

	interval = max((__u32)(200 * USEC_PER_MSEC),
		       min(ca->curr_rtt, (__u32)(ROCCET_MAX_PROBE_INTERVAL_MS * USEC_PER_MSEC)));

	if (!tcp_is_cwnd_limited(sk))
		probe_cwnd = max(tp->snd_cwnd / 3, TCP_INIT_CWND);
	else
		probe_cwnd = max(tp->snd_cwnd / 2, TCP_INIT_CWND);

	ca->probe_min_rtt_until = now + interval;
	ca->cwnd_before_min_rtt_probe = tp->snd_cwnd;

	tp->snd_cwnd = min(probe_cwnd, tp->snd_cwnd_clamp);
	ca->curr_min_rtt = U32_MAX;

	ca->refill_until = ca->probe_min_rtt_until + interval;
	ca->flags |= ROCCET_F_PROBE_TIMERS;
	ca->state = RTT_PROBE;
}

static __always_inline void roccet_min_rtt_probe(struct sock *sk, __u32 now)
{
	struct tcp_sock *tp = tcp_sk(sk);
	struct roccettcp *ca = inet_csk_ca(sk);

	if ((ca->flags & ROCCET_F_PROBE_TIMERS) &&
	    time_between32(now, ca->probe_min_rtt_until - ROCCET_MAX_PROBE_INTERVAL_MS * USEC_PER_MSEC,
			   ca->probe_min_rtt_until))
		return;

	if (ca->cwnd_before_min_rtt_probe != 0)
		tp->snd_cwnd = min(ca->cwnd_before_min_rtt_probe, tp->snd_cwnd_clamp);

	ca->cwnd_before_min_rtt_probe = 0;
	ca->state = RTT_PROBE_REFILL;
}

static __always_inline void roccet_rtt_probe_refill(struct roccettcp *ca, __u32 now)
{
	if (!time_between32(now, ca->refill_until - ROCCET_MAX_PROBE_INTERVAL_MS * USEC_PER_MSEC,
			    ca->refill_until))
		ca->state = ORBITER;
}

static __always_inline void bictcp_update(struct roccettcp *ca, __u32 cwnd, __u32 acked)
{
	__u32 delta, bic_target, max_cnt;
	__u64 offs, t;
	__u32 now_jiffies = tcp_jiffies32;

	ca->ack_cnt += acked;

	if (ca->last_cwnd == cwnd && (__s32)(now_jiffies - ca->last_time) <= (__s32)(HZ / 32))
		return;

	if (ca->epoch_start && now_jiffies == ca->last_time)
		goto tcp_friendliness;

	ca->last_cwnd = cwnd;
	ca->last_time = now_jiffies;

	if (ca->epoch_start == 0) {
		ca->epoch_start = now_jiffies;
		ca->ack_cnt = acked;
		ca->tcp_cwnd = cwnd;

		if (ca->last_max_cwnd <= cwnd) {
			ca->bic_K = 0;
			ca->bic_origin_point = cwnd;
		} else {
			ca->bic_K = cubic_root(cube_factor * (__u64)(ca->last_max_cwnd - cwnd));
			ca->bic_origin_point = ca->last_max_cwnd;
		}
	}

	{
		__s32 dt = (__s32)(now_jiffies - ca->epoch_start);

		if (dt < 0)
			dt = 0;
		t = (__u64)(__u32)dt * USEC_PER_JIFFY;
		t += ca->delay_min;
		t <<= BICTCP_HZ;
		t /= USEC_PER_SEC;
	}

	if (t < ca->bic_K)
		offs = ca->bic_K - t;
	else
		offs = t - ca->bic_K;

	delta = (__u32)(((__u64)cube_rtt_scale * offs * offs * offs) >> (10 + 3 * BICTCP_HZ));
	if (t < ca->bic_K)
		bic_target = ca->bic_origin_point - delta;
	else
		bic_target = ca->bic_origin_point + delta;

	if (bic_target > cwnd)
		ca->cnt = cwnd / (bic_target - cwnd);
	else
		ca->cnt = 100 * cwnd;

	if (ca->last_max_cwnd == 0 && ca->cnt > 20)
		ca->cnt = 20;

tcp_friendliness:
	if (tcp_friendliness) {
		__u32 scale = beta_scale;

		delta = (cwnd * scale) >> 3;
		if (ca->ack_cnt > delta && delta > 0) {
			__u32 n = ca->ack_cnt / delta;

			ca->ack_cnt -= n * delta;
			ca->tcp_cwnd += n;
		}

		if (ca->tcp_cwnd > cwnd) {
			delta = ca->tcp_cwnd - cwnd;
			max_cnt = cwnd / delta;
			if (ca->cnt > max_cnt)
				ca->cnt = max_cnt;
		}
	}

	ca->cnt = max(ca->cnt, 2U);
}

static __always_inline void roccet_launch_update(struct sock *sk, __u32 acked)
{
	struct tcp_sock *tp = tcp_sk(sk);
	struct roccettcp *ca = inet_csk_ca(sk);
	__u32 now = now_us32();

	if ((ca->curr_srrtt > sr_rtt_upper_bound &&
	     get_ack_rate_diff(ca) <= ack_rate_diff_ss) ||
	    !tcp_in_slow_start(tp) ||
	    (!tcp_is_cwnd_limited(sk) && (ca->flags & ROCCET_F_INIT_LIMIT))) {
		__u32 new_cwnd;

		ca->epoch_start = 0;

		if (ca->flags & ROCCET_F_INIT_LAUNCH)
			new_cwnd = tp->snd_cwnd / 2;
		else
			new_cwnd = tp->snd_cwnd - (tp->snd_cwnd / 3);

		tp->snd_cwnd = min(max(new_cwnd, TCP_INIT_CWND), tp->snd_cwnd_clamp);
		tp->snd_ssthresh = tp->snd_cwnd;
		ca->roccet_last_event_time_us = now;
		ca->flags |= ROCCET_F_LAST_EV_SET;
		ca->state = ORBITER;
		return;
	}

	acked = tcp_slow_start(tp, acked);
	if (!tcp_in_slow_start(tp)) {
		ca->state = ORBITER;
		ca->epoch_start = 0;
		ca->ack_carry_over = acked;
	}
}

static __always_inline void roccet_orbiter_update(struct sock *sk, __u32 acked)
{
	struct tcp_sock *tp = tcp_sk(sk);
	struct roccettcp *ca = inet_csk_ca(sk);
	__u32 now = now_us32();
	bool evaluate_srrtt = false;
	bool sent_more_than_acked = false;
	__u32 roccet_xj, jitter, sent, received;

	if ((ca->flags & ROCCET_F_LAST_EV_SET) &&
	    time_between32(now, ca->roccet_last_event_time_us - 100 * USEC_PER_MSEC,
			   ca->roccet_last_event_time_us + 100 * USEC_PER_MSEC)) {
		ca->state = DRAIN;
		return;
	}

	if (!time_between32(now,
			    ca->next_min_rtt_probe - 2 * ROCCET_NEXT_MIN_RTT_PROBE_MS * USEC_PER_MSEC,
			    ca->next_min_rtt_probe) &&
	    ca->curr_rtt != U32_MAX) {
		ca->state = RTT_PROBE_ENTER;
		return;
	}

	if ((__s32)(ca->curr_rtt - ca->last_rtt) < 0)
		jitter = ca->last_rtt - ca->curr_rtt;
	else
		jitter = ca->curr_rtt - ca->last_rtt;

	sent = tp->snd_nxt - ca->interval_snd_seq_start;
	received = tp->snd_una - ca->interval_una_seq_start;

	sent_more_than_acked = (__s64)(__s32)(sent - received) >
			       (__s64)(((__u64)tp->snd_cwnd * (__u64)tp->mss_cache) / 100ULL);

	if (!time_between32(now,
			    ca->next_srrtt_check_ts - 2 * ROCCET_MAX_SRRTT_CHECK_INTERVAL_MS * USEC_PER_MSEC,
			    ca->next_srrtt_check_ts)) {
		evaluate_srrtt = true;
		roccet_set_next_srrtt_check_ts(ca, now);
		ca->interval_snd_seq_start = tp->snd_nxt;
		ca->interval_una_seq_start = tp->snd_una;
	}

	if (tcp_in_cwnd_reduction(sk))
		return;

	if (ca->curr_min_rtt > 0)
		roccet_xj = (__u32)(((__u64)jitter * 100ULL) / ca->curr_min_rtt) + sr_rtt_upper_bound;
	else
		roccet_xj = sr_rtt_upper_bound;

	if (ca->curr_srrtt > roccet_xj && evaluate_srrtt && sent_more_than_acked) {
		roccet_congestion_event(sk, now);
		return;
	}

	if (!tcp_is_cwnd_limited(sk) || sent_more_than_acked)
		return;

	if (ca->ack_carry_over) {
		acked += ca->ack_carry_over;
		ca->ack_carry_over = 0;
	}

	bictcp_update(ca, tp->snd_cwnd, acked);
	tcp_cong_avoid_ai(tp, max(1U, ca->cnt), acked);
}

static __always_inline void roccet_handle_state_transitions(struct sock *sk, __u8 prev_state, __u32 now)
{
	struct roccettcp *ca = inet_csk_ca(sk);
	struct tcp_sock *tp = tcp_sk(sk);
	__u32 now_jiffies = tcp_jiffies32;

	if (ca->state == prev_state)
		return;

	if (prev_state == LAUNCH) {
		ca->flags &= ~ROCCET_F_INIT_LAUNCH;
		ca->flags |= ROCCET_F_INIT_LIMIT;
	}

	if (ca->state == ORBITER) {
		roccet_set_next_srrtt_check_ts(ca, now);
		ca->interval_snd_seq_start = tp->snd_nxt;
		ca->interval_una_seq_start = tp->snd_una;

		if (prev_state == RTT_PROBE || prev_state == RTT_PROBE_REFILL) {
			if (ca->epoch_start != 0) {
				ca->epoch_start += now_jiffies - ca->next_min_rtt_probe;
				if (after(ca->epoch_start, now_jiffies))
					ca->epoch_start = now_jiffies;
			}
			roccet_set_next_min_rtt_probe_ts(ca);
		}
	}

	if (ca->state == DRAIN && prev_state == RTT_PROBE_REFILL)
		roccet_set_next_min_rtt_probe_ts(ca);

	if ((prev_state == RTT_PROBE_ENTER || prev_state == RTT_PROBE ||
	     prev_state == RTT_PROBE_REFILL) &&
	    ca->state != RTT_PROBE && ca->state != RTT_PROBE_REFILL) {
		ca->probe_min_rtt_until = 0;
		ca->refill_until = 0;
		ca->flags &= ~ROCCET_F_PROBE_TIMERS;
	}
}

static __always_inline __u32 roccet_handle_recovery(struct sock *sk)
{
	const struct tcp_sock *tp = tcp_sk(sk);
	struct roccettcp *ca = inet_csk_ca(sk);
	__u32 cwnd = tp->snd_cwnd;

	if (ca->state == RTT_PROBE_REFILL)
		ca->state = ORBITER;

	if (ca->state == RTT_PROBE) {
		roccet_min_rtt_probe_ce(ca, cwnd);
		return tp->snd_cwnd;
	}

	if (ca->state == LAUNCH) {
		ca->state = ORBITER;
		return cwnd;
	}

	return max((__u32)(((__u64)cwnd * beta) / BICTCP_BETA_SCALE), 2U);
}

static __always_inline void roccet_update_pacing_rate(struct sock *sk)
{
	struct roccettcp *ca = inet_csk_ca(sk);
	struct tcp_sock *tp = tcp_sk(sk);
	__u64 rate = (__u64)tp->mss_cache * 80000ULL;

	if (ca->state == RTT_PROBE || tp->snd_cwnd >= tp->snd_ssthresh / 2) {
		rate *= 100;
	} else {
		struct net *net = sk->__sk_common.skc_net.net;
		int ss_ratio = 200;

		if (net) {
			int r = net->ipv4.sysctl_tcp_pacing_ss_ratio;

			if (r > 0)
				ss_ratio = r;
		}
		rate *= (__u64)(__u32)ss_ratio;
	}

	rate *= max(tp->snd_cwnd, tp->packets_out);

	if (tp->srtt_us)
		rate /= tp->srtt_us;

	sk->sk_pacing_rate = min(rate, (__u64)sk->sk_max_pacing_rate);
}

static __always_inline void roccet_drain_update(struct sock *sk, __u32 now)
{
	struct tcp_sock *tp = tcp_sk(sk);
	struct roccettcp *ca = inet_csk_ca(sk);

	if (!time_between32(now, ca->roccet_last_event_time_us - 100 * USEC_PER_MSEC,
			    ca->roccet_last_event_time_us + 100 * USEC_PER_MSEC)) {
		if (tcp_in_slow_start(tp))
			ca->state = LAUNCH;
		else
			ca->state = ORBITER;
	}
}

void BPF_STRUCT_OPS(roccet_init, struct sock *sk)
{
	struct roccettcp *ca = inet_csk_ca(sk);

	roccet_reset(sk, ca);
	ca->flags &= ~ROCCET_F_INIT_LIMIT;
	ca->flags |= ROCCET_F_INIT_LAUNCH;

	if (initial_ssthresh)
		tcp_sk(sk)->snd_ssthresh = initial_ssthresh;

	if (sk->sk_pacing_status == SK_PACING_NONE)
		sk->sk_pacing_status = SK_PACING_NEEDED;
}

__u32 BPF_STRUCT_OPS(roccet_recalc_ssthresh, struct sock *sk)
{
	const struct tcp_sock *tp = tcp_sk(sk);
	struct roccettcp *ca = inet_csk_ca(sk);
	__u32 cwnd = tp->snd_cwnd;

	if (ca->state == LAUNCH)
		return cwnd;

	if (ca->state == RTT_PROBE)
		cwnd = ca->cwnd_before_min_rtt_probe;

	ca->epoch_start = 0;

	if (cwnd < ca->last_max_cwnd && fast_convergence)
		ca->last_max_cwnd = (__u32)(((__u64)cwnd * (BICTCP_BETA_SCALE + beta)) /
					    (2 * BICTCP_BETA_SCALE));
	else
		ca->last_max_cwnd = cwnd;

	return max((__u32)(((__u64)cwnd * beta) / BICTCP_BETA_SCALE), 2U);
}

void BPF_STRUCT_OPS(roccet_state, struct sock *sk, __u8 new_state)
{
	struct roccettcp *ca = inet_csk_ca(sk);
	struct tcp_sock *tp = tcp_sk(sk);
	__u32 cwnd;
	__u32 now = now_us32();
	__u8 prev_state = ca->state;

	if (new_state == TCP_CA_Loss) {
		roccet_reset(sk, ca);
		tp->snd_cwnd = min(TCP_INIT_CWND, tp->snd_cwnd_clamp);
		tp->snd_ssthresh = max(tp->snd_ssthresh, tp->snd_cwnd);
	} else if (tcp_in_cwnd_reduction(sk)) {
	} else if (new_state == TCP_CA_CWR) {
		cwnd = tp->snd_cwnd;
		roccet_congestion_event(sk, now);
		if (ca->state != RTT_PROBE_ENTER && ca->state != RTT_PROBE &&
		    ca->state != RTT_PROBE_REFILL)
			ca->last_max_cwnd = cwnd;
	} else if (new_state == TCP_CA_Recovery) {
		cwnd = roccet_handle_recovery(sk);
		tp->snd_cwnd = min(cwnd, tp->snd_cwnd_clamp);
	}

	roccet_handle_state_transitions(sk, prev_state, now);
}

__u32 BPF_STRUCT_OPS(roccet_undo_cwnd, struct sock *sk)
{
	return tcp_reno_undo_cwnd(sk);
}

void BPF_STRUCT_OPS(roccet_cwnd_event, struct sock *sk, enum tcp_ca_event event)
{
	struct roccettcp *ca;
	struct tcp_sock *tp;
	struct net *net;
	__u32 now;
	__u8 prev_state;
	__s32 delta;
	__u8 ss_after_idle = 1;

	if (event != CA_EVENT_TX_START)
		return;

	ca = inet_csk_ca(sk);
	tp = tcp_sk(sk);
	now = tcp_jiffies32;
	prev_state = ca->state;
	delta = (__s32)(now - tp->lsndtime);

	if (ca->epoch_start && delta > 0) {
		ca->epoch_start += (__u32)delta;
		if (after(ca->epoch_start, now))
			ca->epoch_start = now;
	}

	net = sk->__sk_common.skc_net.net;
	if (net)
		ss_after_idle = net->ipv4.sysctl_tcp_slow_start_after_idle;

	if (ss_after_idle && delta >= (__s32)inet_csk(sk)->icsk_rto) {
		tp->snd_ssthresh = tp->snd_cwnd;
		tp->snd_cwnd = min(TCP_INIT_CWND, tp->snd_cwnd_clamp);
		ca->state = LAUNCH;
	}

	roccet_handle_state_transitions(sk, prev_state, now_us32());
}

void BPF_STRUCT_OPS(roccet_acked, struct sock *sk, const struct ack_sample *sample)
{
	struct roccettcp *ca = inet_csk_ca(sk);
	bool after_fast_recovery;
	__u32 delay;

	if (sample->rtt_us < 0)
		return;

	after_fast_recovery = ca->epoch_start && (__s32)(tcp_jiffies32 - ca->epoch_start) < (__s32)HZ;

	if (!after_fast_recovery || ca->state == RTT_PROBE) {
		if (sample->rtt_us > 0) {
			ca->last_rtt = ca->curr_rtt;
			ca->curr_rtt = (__u32)sample->rtt_us;
		}
	}

	if (after_fast_recovery)
		return;

	delay = (__u32)sample->rtt_us;
	if (delay == 0)
		delay = 1;

	if (ca->delay_min == 0 || (__s32)(delay - ca->delay_min) < 0)
		ca->delay_min = delay;
}

void BPF_STRUCT_OPS(roccet_control, struct sock *sk, const struct rate_sample *rs)
{
	struct roccettcp *ca = inet_csk_ca(sk);
	__u32 now = now_us32();
	__u8 prev_state = ca->state;

	update_ack_rate(ca, rs->acked_sacked, now);

	if (rs->acked_sacked > 0) {
		update_min_rtt(ca);
		update_srrtt(ca);
	}

	switch (ca->state) {
	case LAUNCH:
		roccet_launch_update(sk, rs->acked_sacked);
		break;
	case ORBITER:
		roccet_orbiter_update(sk, rs->acked_sacked);
		break;
	case DRAIN:
		roccet_drain_update(sk, now);
		break;
	case RTT_PROBE_ENTER:
		roccet_enter_min_rtt_probe(sk, now);
		break;
	case RTT_PROBE:
		roccet_min_rtt_probe(sk, now);
		break;
	case RTT_PROBE_REFILL:
		roccet_rtt_probe_refill(ca, now);
		break;
	default:
		break;
	}

	roccet_handle_state_transitions(sk, prev_state, now);
	roccet_update_pacing_rate(sk);

	if (!(ca->flags & ROCCET_F_INIT_LIMIT) &&
	    (tcp_is_cwnd_limited(sk) ||
	     !time_between32(now, ca->roccet_last_event_time_us - 500 * USEC_PER_MSEC,
			     ca->roccet_last_event_time_us + 500 * USEC_PER_MSEC)))
		ca->flags |= ROCCET_F_INIT_LIMIT;
}

SEC(".struct_ops.link")
struct tcp_congestion_ops roccet = {
	.init = (void *)roccet_init,
	.ssthresh = (void *)roccet_recalc_ssthresh,
	.set_state = (void *)roccet_state,
	.undo_cwnd = (void *)roccet_undo_cwnd,
	.cwnd_event = (void *)roccet_cwnd_event,
	.pkts_acked = (void *)roccet_acked,
	.cong_control = (void *)roccet_control,
	.name = "roccet",
};
