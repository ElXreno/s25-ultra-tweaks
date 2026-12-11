// SPDX-License-Identifier: GPL-2.0
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <dirent.h>
#include <sched.h>
#include <signal.h>
#include <errno.h>
#include <time.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <linux/netlink.h>
#include <linux/connector.h>
#include <linux/cn_proc.h>

#define TOKEN      "s25tweaks"
#define MAX_MP     512
#define MAX_PKGS   256
#define PATH_MAX_  512
#define SYS_CAP    4096
#define APP_UID    10000

#define PKGXML "/data/system/packages.xml"

static int proc_name(int pid, char *out, size_t n)
{
	char p[64];
	snprintf(p, sizeof(p), "/proc/%d/cmdline", pid);
	int fd = open(p, O_RDONLY | O_CLOEXEC);
	if (fd < 0)
		return -1;
	ssize_t r = read(fd, out, n - 1);
	close(fd);
	if (r <= 0)
		return -1;
	out[r] = '\0';
	return 0;
}

static int proc_uid(int pid)
{
	char p[64];
	snprintf(p, sizeof(p), "/proc/%d", pid);
	struct stat st;
	if (stat(p, &st) != 0)
		return -1;
	return (int)st.st_uid;
}

static int name_matches(const char *name, char pkgs[][128], int npkgs)
{
	for (int i = 0; i < npkgs; i++) {
		size_t l = strlen(pkgs[i]);
		if (strncmp(name, pkgs[i], l) == 0 && (name[l] == '\0' || name[l] == ':'))
			return 1;
	}
	return 0;
}

static char g_hide[MAX_PKGS][128];
static int  g_nhide;
static char g_keep[MAX_PKGS][128];
static int  g_nkeep;
static time_t g_ov_mtime;

static void load_overrides(const char *file)
{
	g_nhide = g_nkeep = 0;
	FILE *f = fopen(file, "re");
	if (!f)
		return;
	char line[256];
	while (fgets(line, sizeof(line), f)) {
		char *s = line;
		while (*s == ' ' || *s == '\t') s++;
		if (*s == '#' || *s == '\n' || *s == '\r' || *s == '\0')
			continue;
		char *e = s + strlen(s);
		while (e > s && (e[-1] == '\n' || e[-1] == '\r' || e[-1] == ' ' || e[-1] == '\t'))
			*--e = '\0';
		int keep = 0;
		if (*s == '-') { keep = 1; s++; while (*s == ' ' || *s == '\t') s++; }
		if (!*s)
			continue;
		if (keep && g_nkeep < MAX_PKGS) {
			strncpy(g_keep[g_nkeep], s, 127); g_keep[g_nkeep][127] = '\0'; g_nkeep++;
		} else if (!keep && g_nhide < MAX_PKGS) {
			strncpy(g_hide[g_nhide], s, 127); g_hide[g_nhide][127] = '\0'; g_nhide++;
		}
	}
	fclose(f);
}

static char (*g_sys)[128];
static int  g_nsys;
static time_t g_sys_mtime;

static int tag_is_system(const char *tag, const char *end)
{
	const char *k = memmem(tag, end - tag, "publicFlags=\"", 13);
	int off = 13;
	if (!k) { k = memmem(tag, end - tag, " flags=\"", 8); off = 8; }
	if (!k)
		return 0;
	long v = strtol(k + off, NULL, 10);
	return (v & 1) || (v & 0x80);
}

static const char *g_sysfile;

static void load_system_list(void)
{
	FILE *f = fopen(g_sysfile, "re");
	if (!f)
		return;
	char line[256];
	while (g_nsys < SYS_CAP && fgets(line, sizeof(line), f)) {
		char *p = line;
		if (strncmp(p, "package:", 8) == 0)
			p += 8;
		size_t l = strcspn(p, " \t\r\n");
		if (l == 0 || l > 127 || !memchr(p, '.', l))
			continue;
		memcpy(g_sys[g_nsys], p, l);
		g_sys[g_nsys][l] = '\0';
		g_nsys++;
	}
	fclose(f);
}

static void load_system_pkgs(void)
{
	g_nsys = 0;
	if (!g_sys) {
		g_sys = malloc((size_t)SYS_CAP * 128);
		if (!g_sys)
			return;
	}
	if (g_sysfile) {
		load_system_list();
		return;
	}
	FILE *f = fopen(PKGXML, "re");
	if (!f)
		return;
	if (fseek(f, 0, SEEK_END) != 0) { fclose(f); return; }
	long sz = ftell(f);
	if (sz <= 0) { fclose(f); return; }
	rewind(f);
	char *buf = malloc((size_t)sz + 1);
	if (!buf) { fclose(f); return; }
	size_t got = fread(buf, 1, (size_t)sz, f);
	fclose(f);
	buf[got] = '\0';

	char *p = buf, *end = buf + got;
	const char *tagkey = "<package name=\"";
	size_t tklen = strlen(tagkey);
	while (g_nsys < SYS_CAP && (p = memmem(p, (size_t)(end - p), tagkey, tklen))) {
		p += tklen;
		char *q = memchr(p, '"', (size_t)(end - p));
		if (!q)
			break;
		char *tagend = memchr(q, '>', (size_t)(end - q));
		if (!tagend)
			tagend = end;
		if (tag_is_system(q, tagend)) {
			size_t l = (size_t)(q - p);
			if (l > 127) l = 127;
			memcpy(g_sys[g_nsys], p, l);
			g_sys[g_nsys][l] = '\0';
			g_nsys++;
		}
		p = tagend;
	}
	free(buf);
}

static int is_system(const char *pkg)
{
	for (int i = 0; i < g_nsys; i++)
		if (strcmp(g_sys[i], pkg) == 0)
			return 1;
	return 0;
}

static void refresh_tables(const char *ovfile)
{
	struct stat st;
	if (stat(g_sysfile ? g_sysfile : PKGXML, &st) == 0 && st.st_mtime != g_sys_mtime) {
		load_system_pkgs();
		g_sys_mtime = st.st_mtime;
	}
	if (ovfile && stat(ovfile, &st) == 0 && st.st_mtime != g_ov_mtime) {
		load_overrides(ovfile);
		g_ov_mtime = st.st_mtime;
	}
}

static int should_hide(int pid, const char *name)
{
	if (proc_uid(pid) < APP_UID)
		return 0;
	if (strstr(name, ":privileged_process"))
		return 0;
	if (name_matches(name, g_keep, g_nkeep))
		return 0;
	if (name_matches(name, g_hide, g_nhide))
		return 1;
	if (g_nsys < 32)
		return 0;
	char base[128];
	size_t i = 0;
	for (; name[i] && name[i] != ':' && i < sizeof(base) - 1; i++)
		base[i] = name[i];
	base[i] = '\0';
	if (!base[0] || !strchr(base, '.'))
		return 0;
	if (strncmp(base, "com.samsung.", 12) == 0 || strncmp(base, "com.sec.", 8) == 0)
		return 0;
	return !is_system(base);
}

static int collect_mounts(int pid, char mps[][PATH_MAX_])
{
	char p[64];
	snprintf(p, sizeof(p), "/proc/%d/mountinfo", pid);
	FILE *f = fopen(p, "re");
	if (!f)
		return 0;
	int n = 0;
	char line[4096];
	while (n < MAX_MP && fgets(line, sizeof(line), f)) {
		if (!strstr(line, TOKEN))
			continue;
		char *mp = NULL;
		int field = 1;
		for (char *c = line; *c; c++) {
			if (*c == ' ') {
				field++;
				if (field == 5) { mp = c + 1; }
				else if (field == 6) { *c = '\0'; break; }
			}
		}
		if (!mp || !*mp)
			continue;
		strncpy(mps[n], mp, PATH_MAX_ - 1);
		mps[n][PATH_MAX_ - 1] = '\0';
		n++;
	}
	fclose(f);
	for (int i = 0; i < n; i++)
		for (int j = i + 1; j < n; j++)
			if (strlen(mps[j]) > strlen(mps[i])) {
				char t[PATH_MAX_];
				strcpy(t, mps[i]); strcpy(mps[i], mps[j]); strcpy(mps[j], t);
			}
	return n;
}

static int proc_ppid(int pid)
{
	char p[64], buf[512];
	snprintf(p, sizeof(p), "/proc/%d/stat", pid);
	int fd = open(p, O_RDONLY | O_CLOEXEC);
	if (fd < 0)
		return -1;
	ssize_t r = read(fd, buf, sizeof(buf) - 1);
	close(fd);
	if (r <= 0)
		return -1;
	buf[r] = '\0';
	char *c = strrchr(buf, ')');
	int ppid = -1;
	if (!c || sscanf(c + 1, " %*c %d", &ppid) != 1)
		return -1;
	return ppid;
}

static int same_ns(int a, int b)
{
	char p[64];
	struct stat sa, sb;
	snprintf(p, sizeof(p), "/proc/%d/ns/mnt", a);
	if (stat(p, &sa) != 0)
		return 0;
	snprintf(p, sizeof(p), "/proc/%d/ns/mnt", b);
	if (stat(p, &sb) != 0)
		return 0;
	return sa.st_ino == sb.st_ino && sa.st_dev == sb.st_dev;
}

static int app_zygote_of(int pid)
{
	char name[256];
	size_t n;
	int cand[2] = { pid, proc_ppid(pid) };
	for (int i = 0; i < 2; i++) {
		if (cand[i] <= 0 || proc_name(cand[i], name, sizeof(name)) != 0)
			continue;
		n = strlen(name);
		if (n > 7 && strcmp(name + n - 7, "_zygote") == 0 && (i == 0 || same_ns(pid, cand[i])))
			return cand[i];
	}
	return 0;
}

static int mount_in_use(int zpid, const char *mp)
{
	char p[64], fp[PATH_MAX_ + 16], tgt[PATH_MAX_];
	snprintf(p, sizeof(p), "/proc/%d/fd", zpid);
	DIR *d = opendir(p);
	if (!d)
		return 0;
	size_t ml = strlen(mp);
	int used = 0;
	struct dirent *e;
	while (!used && (e = readdir(d))) {
		if (e->d_name[0] == '.')
			continue;
		snprintf(fp, sizeof(fp), "%s/%s", p, e->d_name);
		ssize_t r = readlink(fp, tgt, sizeof(tgt) - 1);
		if (r <= 0)
			continue;
		tgt[r] = '\0';
		if (strncmp(tgt, mp, ml) == 0 && (tgt[ml] == '\0' || tgt[ml] == '/'))
			used = 1;
	}
	closedir(d);
	return used;
}

static int hide_in(int pid)
{
	static char mps[MAX_MP][PATH_MAX_];
	int n = collect_mounts(pid, mps);
	if (n == 0)
		return 0;
	int zpid = app_zygote_of(pid);
	if (zpid > 0) {
		int k = 0;
		for (int i = 0; i < n; i++)
			if (!mount_in_use(zpid, mps[i]))
				memmove(mps[k++], mps[i], PATH_MAX_);
		n = k;
		if (n == 0)
			return 0;
	}
	char p[64];
	snprintf(p, sizeof(p), "/proc/%d/ns/mnt", pid);
	int fd = open(p, O_RDONLY | O_CLOEXEC);
	if (fd < 0)
		return -1;
	struct stat ns, ns1, nsme;
	if (fstat(fd, &ns) != 0 || stat("/proc/1/ns/mnt", &ns1) != 0 || stat("/proc/self/ns/mnt", &nsme) != 0 ||
	    (ns.st_ino == ns1.st_ino && ns.st_dev == ns1.st_dev) ||
	    (ns.st_ino == nsme.st_ino && ns.st_dev == nsme.st_dev)) {
		close(fd);
		return 0;
	}
	if (setns(fd, CLONE_NEWNS) != 0) {
		close(fd);
		return -1;
	}
	close(fd);
	int done = 0;
	for (int i = 0; i < n; i++)
		if (umount2(mps[i], MNT_DETACH) == 0)
			done++;
	return done;
}

static int has_module_mounts(int pid)
{
	char p[64], line[4096];
	snprintf(p, sizeof(p), "/proc/%d/mountinfo", pid);
	FILE *f = fopen(p, "re");
	if (!f)
		return 0;
	int found = 0;
	while (!found && fgets(line, sizeof(line), f))
		found = strstr(line, TOKEN) != NULL;
	fclose(f);
	return found;
}

static void hide_fork(int pid)
{
	if (!has_module_mounts(pid))
		return;
	pid_t c = fork();
	if (c == 0) {
		_exit(hide_in(pid) < 0 ? 1 : 0);
	} else if (c > 0) {
		int st;
		waitpid(c, &st, 0);
	}
}

static void sweep(void)
{
	DIR *d = opendir("/proc");
	if (!d)
		return;
	struct dirent *e;
	char name[256];
	while ((e = readdir(d))) {
		int pid = atoi(e->d_name);
		if (pid <= 0)
			continue;
		if (proc_name(pid, name, sizeof(name)) == 0 && should_hide(pid, name))
			hide_fork(pid);
	}
	closedir(d);
}

static int open_proc_socket(void)
{
	int s = socket(PF_NETLINK, SOCK_DGRAM | SOCK_CLOEXEC, NETLINK_CONNECTOR);
	if (s < 0)
		return -1;
	int rcv = 4 << 20;
	if (setsockopt(s, SOL_SOCKET, SO_RCVBUFFORCE, &rcv, sizeof(rcv)) != 0)
		setsockopt(s, SOL_SOCKET, SO_RCVBUF, &rcv, sizeof(rcv));
	struct sockaddr_nl addr = { .nl_family = AF_NETLINK, .nl_pid = 0, .nl_groups = CN_IDX_PROC };
	if (bind(s, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
		close(s);
		return -1;
	}
	struct {
		struct nlmsghdr nlh;
		struct cn_msg cn;
		enum proc_cn_mcast_op op;
	} __attribute__((packed)) sub = {0};
	sub.nlh.nlmsg_len = sizeof(sub);
	sub.nlh.nlmsg_type = NLMSG_DONE;
	sub.nlh.nlmsg_pid = (unsigned)getpid();
	sub.cn.id.idx = CN_IDX_PROC;
	sub.cn.id.val = CN_VAL_PROC;
	sub.cn.len = sizeof(enum proc_cn_mcast_op);
	sub.op = PROC_CN_MCAST_LISTEN;
	if (send(s, &sub, sizeof(sub), 0) != (ssize_t)sizeof(sub)) {
		close(s);
		return -1;
	}
	return s;
}

static int daemon_loop(const char *ovfile)
{
	int ofd = open("/proc/self/oom_score_adj", O_WRONLY | O_CLOEXEC);
	if (ofd >= 0) {
		if (write(ofd, "-1000", 5) < 0) {}
		close(ofd);
	}
	signal(SIGCHLD, SIG_IGN);
	refresh_tables(ovfile);

	int s = open_proc_socket();
	if (s < 0) {
		perror("hidemnt: process events");
		return 1;
	}
	sweep();

	char buf[4096];
	char name[256];
	for (;;) {
		ssize_t len = recv(s, buf, sizeof(buf), 0);
		if (len < 0 && errno == EINTR)
			continue;
		if (len < 0 && errno == ENOBUFS) {
			refresh_tables(ovfile);
			sweep();
			continue;
		}
		if (len <= 0) {
			close(s);
			while ((s = open_proc_socket()) < 0)
				sleep(5);
			refresh_tables(ovfile);
			sweep();
			continue;
		}
		refresh_tables(ovfile);
		for (struct nlmsghdr *nlh = (struct nlmsghdr *)buf; NLMSG_OK(nlh, (unsigned)len);
		     nlh = NLMSG_NEXT(nlh, len)) {
			if (nlh->nlmsg_type != NLMSG_DONE)
				continue;
			struct cn_msg *cn = (struct cn_msg *)NLMSG_DATA(nlh);
			struct proc_event *ev = (struct proc_event *)cn->data;
			int pid = 0;
			if (ev->what == PROC_EVENT_COMM)
				pid = ev->event_data.comm.process_pid;
			else if (ev->what == PROC_EVENT_EXEC)
				pid = ev->event_data.exec.process_pid;
			else
				continue;
			if (pid <= 0)
				continue;
			if (proc_name(pid, name, sizeof(name)) == 0 && should_hide(pid, name))
				hide_fork(pid);
		}
	}
}

int main(int argc, char **argv)
{
	if (argc == 3 && strcmp(argv[1], "once") == 0) {
		int r = hide_in(atoi(argv[2]));
		if (r < 0) {
			fprintf(stderr, "hidemnt: setns/umount failed for pid %s\n", argv[2]);
			return 1;
		}
		printf("hidemnt: %d mounts hidden from pid %s\n", r, argv[2]);
		return 0;
	}
	if (argc == 3 && strcmp(argv[1], "rdonly") == 0) {
		if (mount(NULL, argv[2], NULL, MS_REMOUNT | MS_BIND | MS_RDONLY, NULL) != 0) {
			fprintf(stderr, "hidemnt: remount %s read-only: %s\n", argv[2], strerror(errno));
			return 1;
		}
		return 0;
	}
	if ((argc == 3 || argc == 4) && strcmp(argv[1], "daemon") == 0) {
		if (argc == 4)
			g_sysfile = argv[3];
		return daemon_loop(argv[2]);
	}

	fprintf(stderr, "usage: %s once <pid> | rdonly <path> | daemon <override-file> [<system-package-list>]\n", argv[0]);
	return 2;
}
